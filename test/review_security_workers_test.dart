import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quotimate/app_state.dart';
import 'package:quotimate/models.dart';
import 'package:quotimate/pages/quotes_page.dart';
import 'package:quotimate/pages/workers_page.dart';
import 'package:quotimate/services/html_review_service.dart';
import 'package:quotimate/services/review_server_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Raw HTTP/1.1 request over [Socket] so tests hit the real local
/// [ReviewServerService] without being intercepted by Flutter's mocked
/// [TestWidgetsFlutterBinding] [HttpOverrides].
Future<({int statusCode, String body})> _localHttp(
  int port,
  String method,
  String path, {
  String? jsonBody,
}) async {
  final socket = await Socket.connect('127.0.0.1', port);
  try {
    final bodyBytes = jsonBody == null ? <int>[] : utf8.encode(jsonBody);
    final req = StringBuffer()
      ..write('$method $path HTTP/1.1\r\n')
      ..write('Host: 127.0.0.1:$port\r\n')
      ..write('Connection: close\r\n');
    if (jsonBody != null) {
      req
        ..write('Content-Type: application/json\r\n')
        ..write('Content-Length: ${bodyBytes.length}\r\n');
    }
    req.write('\r\n');
    socket.add(utf8.encode(req.toString()));
    if (bodyBytes.isNotEmpty) socket.add(bodyBytes);
    await socket.flush();

    final raw = await socket.fold<List<int>>(<int>[], (acc, chunk) => acc..addAll(chunk));
    final text = utf8.decode(raw, allowMalformed: true);
    final splitIdx = text.indexOf('\r\n\r\n');
    final head = splitIdx == -1 ? text : text.substring(0, splitIdx);
    final body = splitIdx == -1 ? '' : text.substring(splitIdx + 4);
    final statusLine = head.split('\r\n').first;
    final code = int.parse(statusLine.split(' ')[1]);
    return (statusCode: code, body: body);
  } finally {
    socket.destroy();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const validPngB64 =
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';
  const otherValidPngB64 = 'AAAA';

  tearDown(() async {
    await ReviewServerService().stop();
  });

  group('Signature integrity hash & HTML viewer', () {
    late AppState state;

    setUp(() async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      state = AppState();
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });

    tearDown(() {
      state.dispose();
    });

    test('markQuoteSigned & markInvoiceSigned compute SHA-256 hash and revoke link', () {
      final quote = Quote(
        id: 'Q-101',
        clientId: 'c1',
        clientName: 'Alpha Builders',
        date: DateTime(2026, 12, 1),
        expiryDate: DateTime(2026, 12, 31),
        status: QuoteStatus.pending,
        categories: [],
      );
      state.addQuote(quote);
      state.refreshShareToken(quote.id);
      expect(quote.shareToken, isNotNull);
      expect(quote.shareTokenExpiry, isNotNull);

      final signedAt = DateTime(2026, 12, 2, 10, 30);
      state.markQuoteSigned(quote.id, validPngB64, signedAt);

      final expectedHash = AppState.computeSignatureHash(validPngB64);
      expect(quote.signatureHash, expectedHash);
      expect(quote.shareTokenExpiry, signedAt);
      expect(AppState.verifySignatureHash(validPngB64, expectedHash), isTrue);
      expect(AppState.verifySignatureHash(otherValidPngB64, expectedHash), isFalse);

      final invoice = Invoice(
        id: 'INV-101',
        quoteId: 'Q-101',
        clientId: 'c1',
        clientName: 'Alpha Builders',
        amount: 5000,
        date: DateTime(2026, 12, 1),
        dueDate: DateTime(2026, 12, 15),
        status: InvoiceStatus.sent,
        categories: [],
      );
      state.addInvoice(invoice);
      state.refreshInvoiceShareToken(invoice.id);
      state.markInvoiceSigned(invoice.id, validPngB64, signedAt);

      expect(invoice.signatureHash, expectedHash);
      expect(invoice.shareTokenExpiry, signedAt);
    });

    test('HTML viewer renders existing signature instead of blank canvas when signed', () {
      final quote = Quote(
        id: 'Q-202',
        clientId: 'c1',
        clientName: 'Signed Client',
        date: DateTime(2026, 12, 1),
        expiryDate: DateTime(2026, 12, 31),
        status: QuoteStatus.approved,
        signatureData: validPngB64,
        signedAt: DateTime(2026, 12, 3, 14, 15),
        signerName: 'Jane Wanjiku',
        signerPhone: '+254712345678',
        signatureHash: AppState.computeSignatureHash(validPngB64),
        categories: [],
      );

      final html = HtmlReviewService.generateQuoteHtml(quote, state);
      expect(html, contains('id="existing-sig-img"'));
      expect(html, contains('data:image/png;base64,$validPngB64'));
      expect(html, contains('Jane Wanjiku'));
      expect(html, contains('Signed & Sealed'));
      expect(html, isNot(contains('<canvas id="sig-canvas"')));
    });

    test('HTML JS stamps signatureHash and shareTokenExpiry into Firestore PATCH', () {
      final quote = Quote(
        id: 'Q-203',
        clientId: 'c1',
        clientName: 'Unsigned Client',
        date: DateTime(2026, 12, 1),
        expiryDate: DateTime(2026, 12, 31),
        status: QuoteStatus.pending,
        categories: [],
      );

      final html = HtmlReviewService.generateQuoteHtml(quote, state);
      expect(html, contains('function sha256Base64Bytes'));
      expect(html, contains('"signatureHash","shareTokenExpiry"'));
      expect(html, contains('signatureHash: { stringValue: sigHash }'));
      expect(html, contains('shareTokenExpiry: { stringValue: nowIso }'));
    });

    test('ReviewServerService enforces expiry and blocks re-signing & tampered hashes', () async {
      final expiredQuote = Quote(
        id: 'Q-EXP',
        clientId: 'c1',
        clientName: 'Old Client',
        date: DateTime(2026, 10, 1),
        expiryDate: DateTime(2026, 11, 1),
        status: QuoteStatus.pending,
        shareToken: 'tok-exp',
        shareTokenExpiry: DateTime.now().subtract(const Duration(hours: 1)),
        categories: [],
      );
      final signedQuote = Quote(
        id: 'Q-SIGNED',
        clientId: 'c1',
        clientName: 'Already Signed Client',
        date: DateTime(2026, 12, 1),
        expiryDate: DateTime(2026, 12, 31),
        status: QuoteStatus.approved,
        signatureData: validPngB64,
        signatureHash: AppState.computeSignatureHash(validPngB64),
        signedAt: DateTime.now().subtract(const Duration(hours: 2)),
        shareTokenExpiry: DateTime.now().subtract(const Duration(hours: 2)),
        categories: [],
      );
      final activeQuote = Quote(
        id: 'Q-LIVE',
        clientId: 'c1',
        clientName: 'Active Client',
        date: DateTime(2026, 12, 1),
        expiryDate: DateTime(2026, 12, 31),
        status: QuoteStatus.pending,
        categories: [],
      );
      state
        ..addQuote(expiredQuote)
        ..addQuote(signedQuote)
        ..addQuote(activeQuote);
      state.refreshShareToken(activeQuote.id);

      final server = ReviewServerService();
      await server.start(appState: state);
      final port = server.port!;

      // 1. Expired unsigned quote -> 410 Gone
      final expRes = await _localHttp(port, 'GET', '/review?type=quote&id=Q-EXP');
      expect(expRes.statusCode, HttpStatus.gone);
      expect(expRes.body, contains('Link Expired'));

      // 2. Already signed quote -> 200 OK in read-only signed view (no blank canvas)
      final signedRes = await _localHttp(port, 'GET', '/review?type=quote&id=Q-SIGNED');
      expect(signedRes.statusCode, HttpStatus.ok);
      expect(signedRes.body, contains('id="existing-sig-img"'));
      expect(signedRes.body, isNot(contains('<canvas id="sig-canvas"')));

      // 3. POST /api/sign on expired or already-signed -> 410 Gone
      for (final docId in ['Q-EXP', 'Q-SIGNED']) {
        final postRes = await _localHttp(
          port,
          'POST',
          '/api/sign',
          jsonBody: jsonEncode({
            'docId': docId,
            'docType': 'Quotation',
            'signatureData': validPngB64,
            'signatureHash': AppState.computeSignatureHash(validPngB64),
          }),
        );
        expect(postRes.statusCode, HttpStatus.gone);
      }

      // 4. POST /api/sign with mismatched signatureHash -> 400 Bad Request
      final badHashRes = await _localHttp(
        port,
        'POST',
        '/api/sign',
        jsonBody: jsonEncode({
          'docId': 'Q-LIVE',
          'docType': 'Quotation',
          'shareToken': activeQuote.shareToken,
          'signatureData': validPngB64,
          'signatureHash': '0' * 64,
        }),
      );
      expect(badHashRes.statusCode, HttpStatus.badRequest);
    });

    test('Re-opening an updated signed quote revokes old tokens safely and marks Updated & Signed after re-sign', () async {
      final quote = Quote(
        id: 'Q-RESIGN',
        clientId: 'c1',
        clientName: 'Alpha Ltd',
        date: DateTime(2026, 12, 1),
        expiryDate: DateTime(2026, 12, 31),
        status: QuoteStatus.pending,
        categories: [],
      );
      state.addQuote(quote);
      state.refreshShareToken(quote.id);
      final oldToken = quote.shareToken!;

      // Client signs v1 with location metadata
      state.markQuoteSigned(
        quote.id,
        validPngB64,
        DateTime(2026, 12, 2, 9, 0),
        SignatureMetadata(
          signerName: 'Old Signer',
          signerPhone: '+254700000001',
          location: '-1.28638, 36.81722',
        ),
      );
      expect(quote.isSigned, isTrue);

      // Quote gets updated in editor -> updatedAt set & needsResign flagged
      quote.updatedAt = DateTime(2026, 12, 9, 8, 30);
      quote.needsResign = true;
      state.updateQuote(quote);

      // Re-open safely to re-send link
      state.reopenQuoteForResigning(quote.id);
      final newToken = quote.shareToken!;
      expect(newToken, isNot(equals(oldToken)));
      expect(quote.isSigned, isFalse);
      expect(quote.status, QuoteStatus.pending);
      expect(quote.needsResign, isTrue);

      final server = ReviewServerService();
      await server.start(appState: state);
      final port = server.port!;

      // Tokenized URL embeds the new token
      expect(server.getReviewUrl(type: 'quote', id: quote.id), contains('token=$newToken'));

      // Old link is rejected on both GET and POST
      final oldGet = await _localHttp(port, 'GET', '/review?type=quote&id=Q-RESIGN&token=$oldToken');
      expect(oldGet.statusCode, HttpStatus.gone);

      final oldPost = await _localHttp(
        port,
        'POST',
        '/api/sign',
        jsonBody: jsonEncode({
          'docId': 'Q-RESIGN',
          'docType': 'Quotation',
          'shareToken': oldToken,
          'signatureData': otherValidPngB64,
        }),
      );
      expect(oldPost.statusCode, HttpStatus.gone);

      // New link opens the signing pad with the update notice
      final newGet = await _localHttp(port, 'GET', '/review?type=quote&id=Q-RESIGN&token=$newToken');
      expect(newGet.statusCode, HttpStatus.ok);
      expect(newGet.body, contains('Updated Quotation'));
      expect(newGet.body, contains('<canvas id="sig-canvas"'));

      // Signing with new token succeeds, clears needsResign, and does NOT carry over stale location
      final newPost = await _localHttp(
        port,
        'POST',
        '/api/sign',
        jsonBody: jsonEncode({
          'docId': 'Q-RESIGN',
          'docType': 'Quotation',
          'shareToken': newToken,
          'signatureData': otherValidPngB64,
          'signatureHash': AppState.computeSignatureHash(otherValidPngB64),
          'signerName': 'New Signer',
        }),
      );
      expect(newPost.statusCode, HttpStatus.ok);
      expect(quote.isSigned, isTrue);
      expect(quote.needsResign, isFalse);
      expect(quote.isUpdated, isTrue);
      expect(quote.signerName, 'New Signer');
      expect(quote.signerLocation, isNull);

      // HTML viewer now shows "Updated & Signed"
      final signedHtml = HtmlReviewService.generateQuoteHtml(quote, state);
      expect(signedHtml, contains('Updated & Signed'));
    });

    testWidgets('QuotesPage shows Updated & Signed badge after updated quote is re-signed', (tester) async {
      late AppState widgetState;
      await tester.runAsync(() async {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        widgetState = AppState();
        await Future<void>.delayed(const Duration(milliseconds: 250));
      });

      final q1 = Quote(
        id: 'Q-US-1',
        clientId: 'c1',
        clientName: 'Signed After Update Client',
        date: DateTime(2026, 12, 1),
        expiryDate: DateTime(2026, 12, 31),
        status: QuoteStatus.approved,
        updatedAt: DateTime(2026, 12, 9),
        signatureData: validPngB64,
        signedAt: DateTime(2026, 12, 9, 9, 0),
        needsResign: false,
        categories: [],
      );
      final q2 = Quote(
        id: 'Q-US-2',
        clientId: 'c2',
        clientName: 'Needs Resign Client',
        date: DateTime(2026, 12, 1),
        expiryDate: DateTime(2026, 12, 31),
        status: QuoteStatus.approved,
        updatedAt: DateTime(2026, 12, 9),
        signatureData: validPngB64,
        signedAt: DateTime(2026, 12, 2),
        needsResign: true,
        categories: [],
      );
      widgetState
        ..addQuote(q1)
        ..addQuote(q2);

      await tester.pumpWidget(
        AppStateProvider(
          state: widgetState,
          child: const MaterialApp(
            home: Scaffold(body: QuotesPage()),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Updated & Signed'), findsOneWidget);
      expect(find.text('Updated · Re-sign'), findsOneWidget);

      widgetState.dispose();
    });
  });

  group('Workers Register CRUD, persistence & UI', () {
    test('Worker CRUD, attendance, payments, project unlink, and persistence', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final state = AppState();
      await Future<void>.delayed(const Duration(milliseconds: 250));

      final proj = Project(
        id: 'proj-1',
        number: 1,
        name: 'Kilimani Site',
        clientId: 'c1',
        clientName: 'Client A',
        startDate: DateTime(2026, 12, 1),
      );
      state.addProject(proj);

      final worker = Worker(
        id: 'w-1',
        name: 'John Kamau',
        role: 'Mason',
        phone: '+254700111222',
        dailyRate: 1500,
        projectId: proj.id,
        projectName: proj.name,
      );
      state.addWorker(worker);

      final today = DateTime.now();
      state.addWorkerAttendance(
        worker.id,
        AttendanceEntry(id: 'a1', date: today, fullDay: true),
      );
      // Same-day replacement (idempotent): update today from full to half day
      state.addWorkerAttendance(
        worker.id,
        AttendanceEntry(id: 'a2', date: today, fullDay: false),
      );
      state.addWorkerAttendance(
        worker.id,
        AttendanceEntry(
          id: 'a3',
          date: today.subtract(const Duration(days: 1)),
          fullDay: true,
        ),
      );
      state.addWorkerPayment(
        worker.id,
        WagePayment(id: 'p1', date: today, amount: 1000, notes: 'Advance'),
      );

      final saved = state.getWorker(worker.id)!;
      expect(saved.attendance.length, 2);
      expect(saved.totalDaysWorked, 1.5);
      expect(saved.totalWagesEarned, 2250);
      expect(saved.totalPaid, 1000);
      expect(saved.balance, 1250);

      // Unlink when project is deleted
      state.deleteProject(proj.id);
      expect(saved.projectId, isNull);
      expect(saved.projectName, isNull);

      // Allow fire-and-forget _save() calls to flush to SharedPreferences
      await Future<void>.delayed(const Duration(milliseconds: 250));
      state.dispose();

      // Reload into a fresh AppState to verify SharedPreferences persistence
      final reloaded = AppState();
      await Future<void>.delayed(const Duration(milliseconds: 250));
      final loadedWorker = reloaded.getWorker('w-1');
      expect(loadedWorker, isNotNull);
      expect(loadedWorker!.name, 'John Kamau');
      expect(loadedWorker.totalDaysWorked, 1.5);
      expect(loadedWorker.balance, 1250);
      reloaded.dispose();
    });

    testWidgets('WorkersPage renders registered workers and KPI totals', (tester) async {
      late AppState state;
      await tester.runAsync(() async {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        state = AppState();
        await Future<void>.delayed(const Duration(milliseconds: 250));
      });

      state.addWorker(Worker(
        id: 'w-ui-1',
        name: 'Grace Njeri',
        role: 'Painter',
        dailyRate: 1800,
      ));

      await tester.pumpWidget(
        AppStateProvider(
          state: state,
          child: const MaterialApp(
            home: Scaffold(body: WorkersPage()),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Grace Njeri'), findsOneWidget);
      expect(find.text('New Worker'), findsOneWidget);
      expect(find.text('Mark Full Day'), findsOneWidget);

      state.dispose();
    });
  });
}
