// services/review_server_service.dart — Embedded HTTP Review Server for QuotiMate
// Allows clients on the local network (Wi-Fi / Hotspot) to open review links and submit signatures directly back to the app in real time.

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:io';
import 'package:flutter/foundation.dart';
import '../app_state.dart';
import '../models.dart';
import 'html_review_service.dart';
import 'notification_service.dart';

class ReviewServerService {
  static final ReviewServerService _instance = ReviewServerService._internal();
  factory ReviewServerService() => _instance;
  ReviewServerService._internal();

  HttpServer? _server;
  int? _port;
  String? _localIp;
  AppState? _appState;

  bool get isRunning => _server != null;
  int? get port => _port;
  String? get localIp => _localIp;

  Future<void> start({required AppState appState}) async {
    _appState = appState;
    if (_server != null) return;

    try {
      _localIp = await _findLocalIp();

      // Attempt standard port 8080, fallback to system-assigned available port
      try {
        _server = await HttpServer.bind(InternetAddress.anyIPv4, 8080);
      } catch (_) {
        _server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
      }

      _port = _server!.port;
      debugPrint('QuotiMate Review Server listening on http://$_localIp:$_port');

      _server!.listen(_handleRequest, onError: (e) {
        debugPrint('Review Server error: $e');
      });
    } catch (e) {
      debugPrint('Could not start Review Server: $e');
    }
  }

  Future<void> stop() async {
    await _server?.close(force: true);
    _server = null;
    _port = null;
  }

  String getReviewUrl({required String type, required String id, String? token}) {
    final ip = _localIp ?? 'localhost';
    final p = _port ?? 8080;
    var effectiveToken = token;
    if ((effectiveToken == null || effectiveToken.isEmpty) && _appState != null) {
      if (type == 'invoice') {
        effectiveToken = _appState!.invoices
            .where((i) => i.id == id)
            .firstOrNull
            ?.shareToken;
      } else {
        effectiveToken = _appState!.quotes
            .where((q) => q.id == id)
            .firstOrNull
            ?.shareToken;
      }
    }
    final tokenParam = (effectiveToken != null && effectiveToken.isNotEmpty)
        ? '&token=${Uri.encodeComponent(effectiveToken)}'
        : '';
    return 'http://$ip:$p/review?type=$type&id=${Uri.encodeComponent(id)}$tokenParam';
  }

  Future<String> _findLocalIp() async {
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLinkLocal: false,
      );
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          if (!addr.isLoopback) {
            return addr.address;
          }
        }
      }
    } catch (e) {
      debugPrint('Error finding local IP: $e');
    }
    return 'localhost';
  }

  Future<void> _handleRequest(HttpRequest request) async {
    final res = request.response;

    // The review page is served by this same LAN origin. Do not expose the
    // signing endpoint to arbitrary browser origins.
    final allowedOrigin = 'http://$_localIp:$_port';
    final requestOrigin = request.headers.value(HttpHeaders.originHeader);
    if (requestOrigin != null && requestOrigin != allowedOrigin) {
      res.statusCode = HttpStatus.forbidden;
      await res.close();
      return;
    }
    res.headers.set('Access-Control-Allow-Origin', allowedOrigin);
    res.headers.set('Vary', 'Origin');
    res.headers.set('Access-Control-Allow-Methods', 'GET, POST, OPTIONS');
    res.headers.set('Access-Control-Allow-Headers', 'Content-Type');

    if (request.method == 'OPTIONS') {
      res.statusCode = HttpStatus.noContent;
      await res.close();
      return;
    }

    final path = request.uri.path;

    if (request.method == 'GET' && path == '/review') {
      await _handleReviewPage(request, res);
    } else if (request.method == 'POST' && path == '/api/sign') {
      await _handleSignApi(request, res);
    } else if (request.method == 'GET' && path == '/health') {
      res.statusCode = HttpStatus.ok;
      res.headers.contentType = ContentType.json;
      res.write(jsonEncode({'status': 'ok', 'app': 'QuotiMate', 'time': DateTime.now().toIso8601String()}));
      await res.close();
    } else {
      res.statusCode = HttpStatus.notFound;
      res.write('Not Found');
      await res.close();
    }
  }

  Future<void> _handleReviewPage(HttpRequest request, HttpResponse res) async {
    if (_appState == null) {
      res.statusCode = HttpStatus.internalServerError;
      res.write('App state not available');
      await res.close();
      return;
    }

    final type = request.uri.queryParameters['type'] ?? 'quote';
    final id = request.uri.queryParameters['id'] ?? '';
    final reqToken = request.uri.queryParameters['token'] ?? '';
    final serverUrl = 'http://$_localIp:$_port';
    if (type != 'quote' && type != 'quotation' && type != 'invoice') {
      res.statusCode = HttpStatus.badRequest;
      res.write('Unsupported document type.');
      await res.close();
      return;
    }

    if (type == 'invoice') {
      final invoice = _appState!.invoices.where((i) => i.id == id).firstOrNull;
      if (invoice == null) {
        res.statusCode = HttpStatus.notFound;
        res.write('Invoice #$id not found in QuotiMate.');
        await res.close();
        return;
      }
      // Already-signed invoices are served in read-only signed mode (showing the
      // existing signature). Unsigned links past their expiry or carrying a
      // superseded token show the expired page.
      final alreadySigned = (invoice.signatureData ?? '').isNotEmpty;
      final expiry = invoice.shareTokenExpiry;
      final expired = expiry != null && DateTime.now().isAfter(expiry);
      final tokenMismatch = invoice.shareToken == null ||
          invoice.shareToken!.isEmpty || reqToken.isEmpty ||
          reqToken != invoice.shareToken;
      if (tokenMismatch || (!alreadySigned && expired)) {
        res.statusCode = HttpStatus.gone;
        res.headers.contentType = ContentType('text', 'html', charset: 'utf-8');
        res.write(_expiredHtml(
          docType: 'Invoice',
          docId: id,
          companyName: _appState!.companyName,
          alreadySigned: false,
          signerName: invoice.signerName,
          signedAt: invoice.signedAt,
        ));
        await res.close();
        return;
      }
      final html = HtmlReviewService.generateInvoiceHtml(invoice, _appState!, serverUrl: serverUrl);
      res.statusCode = HttpStatus.ok;
      res.headers.contentType = ContentType('text', 'html', charset: 'utf-8');
      res.write(html);
      await res.close();
      return;
    }

    // Default: Quotation
    final quote = _appState!.quotes.where((q) => q.id == id).firstOrNull;
    if (quote == null) {
      res.statusCode = HttpStatus.notFound;
      res.write('Quotation #$id not found in QuotiMate.');
      await res.close();
      return;
    }

    // Already-signed quotes are served in read-only signed mode (showing the
    // existing signature). Unsigned links past their expiry or carrying a
    // superseded token show the expired page.
    final alreadySigned = (quote.signatureData ?? '').isNotEmpty;
    final expiry = quote.shareTokenExpiry;
    final expired = expiry != null && DateTime.now().isAfter(expiry);
    final tokenMismatch = quote.shareToken == null ||
        quote.shareToken!.isEmpty || reqToken.isEmpty ||
        reqToken != quote.shareToken;
    if (tokenMismatch || (!alreadySigned && expired)) {
      res.statusCode = HttpStatus.gone;
      res.headers.contentType = ContentType('text', 'html', charset: 'utf-8');
      res.write(_expiredHtml(
        docType: 'Quotation',
        docId: id,
        companyName: _appState!.companyName,
        alreadySigned: false,
        signerName: quote.signerName,
        signedAt: quote.signedAt,
      ));
      await res.close();
      return;
    }

    final html = HtmlReviewService.generateQuoteHtml(quote, _appState!, serverUrl: serverUrl);
    res.statusCode = HttpStatus.ok;
    res.headers.contentType = ContentType('text', 'html', charset: 'utf-8');
    res.write(html);
    await res.close();
  }

  Future<void> _handleSignApi(HttpRequest request, HttpResponse res) async {
    if (_appState == null) {
      res.statusCode = HttpStatus.internalServerError;
      res.write(jsonEncode({'error': 'App state not available'}));
      await res.close();
      return;
    }

    try {
      const maxBodyBytes = 2 * 1024 * 1024;
      if (request.contentLength > maxBodyBytes) {
        res.statusCode = HttpStatus.requestEntityTooLarge;
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode({'error': 'Signature request is too large.'}));
        await res.close();
        return;
      }
      final bodyBytes = BytesBuilder(copy: false);
      var receivedBytes = 0;
      await for (final chunk in request) {
        receivedBytes += chunk.length;
        if (receivedBytes > maxBodyBytes) {
          res.statusCode = HttpStatus.requestEntityTooLarge;
          res.headers.contentType = ContentType.json;
          res.write(jsonEncode({'error': 'Signature request is too large.'}));
          await res.close();
          return;
        }
        bodyBytes.add(chunk);
      }
      final bodyStr = utf8.decode(bodyBytes.takeBytes());
      final decoded = jsonDecode(bodyStr);
      if (decoded is! Map<String, dynamic>) {
        res.statusCode = HttpStatus.badRequest;
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode({'error': 'Invalid request body.'}));
        await res.close();
        return;
      }
      final data = decoded;

      final docId = data['docId'] as String? ?? '';
      final docType = data['docType'] as String? ?? 'Quotation';
      final sigBase64 = data['signatureData'] as String? ?? '';
      final signedAtStr = data['signedAt'] as String?;
      final signedAt = signedAtStr == null
          ? DateTime.now()
          : DateTime.tryParse(signedAtStr);
      if (signedAt == null) {
        res.statusCode = HttpStatus.badRequest;
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode({'error': 'Invalid signing timestamp.'}));
        await res.close();
        return;
      }

      String? text(String key) {
        final v = data[key];
        return v is String && v.trim().isNotEmpty ? v.trim() : null;
      }

      final meta = SignatureMetadata(
        signerName: text('signerName'),
        signerPhone: text('signerPhone'),
        device: text('signerDevice'),
        appVersion: text('signerAppVersion'),
        location: text('signerLocation'),
      );

      if (docId.isEmpty || sigBase64.isEmpty) {
        res.statusCode = HttpStatus.badRequest;
        res.write(jsonEncode({'error': 'Missing docId or signatureData'}));
        await res.close();
        return;
      }

      // The browser client always submits a SHA-256 digest of the decoded PNG.
      // Requiring it prevents unverifiable payloads from being accepted.
      final submittedHash = text('signatureHash');
      if (submittedHash == null ||
          !RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(submittedHash) ||
          !AppState.verifySignatureHash(sigBase64, submittedHash)) {
        res.statusCode = HttpStatus.badRequest;
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode({'error': 'Signature integrity check failed.'}));
        await res.close();
        return;
      }
      try {
        final rawSignature = sigBase64.contains(',')
            ? sigBase64.substring(sigBase64.indexOf(',') + 1)
            : sigBase64;
        final signatureBytes = base64Decode(rawSignature);
        if (signatureBytes.length < 8 ||
            signatureBytes[0] != 0x89 ||
            signatureBytes[1] != 0x50 ||
            signatureBytes[2] != 0x4E ||
            signatureBytes[3] != 0x47) {
          throw const FormatException('Signature is not a PNG image.');
        }
      } catch (_) {
        res.statusCode = HttpStatus.badRequest;
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode({'error': 'Invalid signature image.'}));
        await res.close();
        return;
      }
      final normalizedType = docType.toLowerCase();
      if (normalizedType != 'invoice' && normalizedType != 'quotation') {
        res.statusCode = HttpStatus.badRequest;
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode({'error': 'Unsupported document type.'}));
        await res.close();
        return;
      }
      final isInvoice = normalizedType == 'invoice';
      final submittedToken = text('shareToken') ?? '';
      final exists = isInvoice
          ? _appState!.invoices.any((i) => i.id == docId)
          : _appState!.quotes.any((q) => q.id == docId);
      if (!exists) {
        res.statusCode = HttpStatus.notFound;
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode({'error': 'Document not found.'}));
        await res.close();
        return;
      }
      if (submittedToken.isEmpty) {
        res.statusCode = HttpStatus.forbidden;
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode({'error': 'A valid review token is required.'}));
        await res.close();
        return;
      }

      // Block submissions against expired, superseded-token, or already-signed links
      if (isInvoice) {
        final inv = _appState!.invoices.where((i) => i.id == docId).firstOrNull;
        if (inv != null) {
          final alreadySigned = (inv.signatureData ?? '').isNotEmpty;
          final expiry = inv.shareTokenExpiry;
          final tokenMismatch = inv.shareToken == null ||
              inv.shareToken!.isEmpty || submittedToken != inv.shareToken;
          if (alreadySigned || tokenMismatch || (expiry != null && DateTime.now().isAfter(expiry))) {
            res.statusCode = HttpStatus.gone;
            res.headers.contentType = ContentType.json;
            res.write(jsonEncode({'error': 'This review link has expired, been replaced, or the document is already signed.'}));
            await res.close();
            return;
          }
        }
      } else {
        final q = _appState!.quotes.where((q) => q.id == docId).firstOrNull;
        if (q != null) {
          final alreadySigned = (q.signatureData ?? '').isNotEmpty;
          final expiry = q.shareTokenExpiry;
          final tokenMismatch = q.shareToken == null ||
              q.shareToken!.isEmpty || submittedToken != q.shareToken;
          if (alreadySigned || tokenMismatch || (expiry != null && DateTime.now().isAfter(expiry))) {
            res.statusCode = HttpStatus.gone;
            res.headers.contentType = ContentType.json;
            res.write(jsonEncode({'error': 'This review link has expired, been replaced, or the document is already signed.'}));
            await res.close();
            return;
          }
        }
      }
      if (exists) {
        final String clientName;
        if (isInvoice) {
          _appState!.markInvoiceSigned(docId, sigBase64, signedAt, meta);
          clientName =
              _appState!.invoices.firstWhere((i) => i.id == docId).clientName;
        } else {
          _appState!.markQuoteSigned(docId, sigBase64, signedAt, meta);
          clientName =
              _appState!.quotes.firstWhere((q) => q.id == docId).clientName;
        }
        _appState!.announceSignatureApplied(clientName, docId, meta);
      }

      final who = meta.signerName ?? 'Client';
      final evidence = <String>[
        if (meta.signerPhone != null) 'WhatsApp ${meta.signerPhone}',
        if (meta.location != null) 'Location ${meta.location}',
        if (meta.device != null) meta.device!,
      ];

      try {
        await NotificationService().showInstantNotification(
          id: docId.hashCode,
          title: exists ? '$docType signed by $who ✍️' : '$docType signature received',
          body: exists
              ? '$who approved $docType #$docId. '
                  '${evidence.isEmpty ? 'PDF updated in QuotiMate.' : '${evidence.join(' · ')}.'}'
              : 'Signature for $docType #$docId arrived but that document is not in this app.',
        );
      } catch (e) {
        debugPrint('Notification notice: $e');
      }

      res.statusCode = HttpStatus.ok;
      res.headers.contentType = ContentType.json;
      res.write(jsonEncode({
        'success': true,
        'applied': exists,
        'docId': docId,
        'docType': docType,
        'message': exists
            ? 'Signature recorded and applied in QuotiMate app.'
            : 'Signature received but $docType #$docId is not open in QuotiMate.',
      }));
      await res.close();
    } catch (e) {
      debugPrint('Error handling sign API: $e');
      res.statusCode = HttpStatus.internalServerError;
      res.headers.contentType = ContentType.json;
      res.write(jsonEncode({'error': e.toString()}));
      await res.close();
    }
  }

  static String _htmlEscape(String value) => value
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&#39;');

  /// A clean "expired / already signed" page shown instead of the signing pad.
  static String _expiredHtml({
    required String docType,
    required String docId,
    required String companyName,
    required bool alreadySigned,
    String? signerName,
    DateTime? signedAt,
  }) {
    final title = alreadySigned ? '✅ Already Signed' : '⏰ Link Expired';
    final safeType = _htmlEscape(docType);
    final safeId = _htmlEscape(docId);
    final safeCompany = _htmlEscape(companyName);
    final safeSigner = _htmlEscape(signerName ?? '');
    final detail = alreadySigned
        ? 'This $safeType was already signed${safeSigner.isNotEmpty ? ' by <strong>$safeSigner</strong>' : ''}${signedAt != null ? ' on ${signedAt.toLocal().toString().substring(0, 16)}' : ''}. No further signatures are accepted.'
        : 'This review link has expired. Please contact $safeCompany for a fresh link.';
    return '''<!DOCTYPE html><html lang="en"><head>
<meta charset="UTF-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>$title — $safeType $safeId</title>
<style>body{font-family:sans-serif;background:#0f172a;display:flex;align-items:center;justify-content:center;min-height:100vh;margin:0;}
.card{background:#fff;border-radius:16px;padding:40px 32px;max-width:460px;text-align:center;box-shadow:0 10px 40px rgba(0,0,0,.3);}
h1{font-size:48px;margin:0 0 12px}h2{color:#1E2733;font-size:22px;margin:0 0 16px}
p{color:#475569;line-height:1.6;font-size:15px}
.badge{display:inline-block;padding:6px 16px;border-radius:20px;font-size:13px;font-weight:700;margin-top:20px;}
.signed{background:#d1fae5;color:#065f46}.expired{background:#fef3c7;color:#92400e}</style></head>
<body><div class="card">
<h1>${alreadySigned ? '✅' : '⏰'}</h1>
<h2>$title</h2>
<p>$detail</p>
<p style="font-size:13px;color:#94a3b8;margin-top:12px">$safeType #$safeId &bull; $safeCompany</p>
<span class="badge ${alreadySigned ? 'signed' : 'expired'}">${alreadySigned ? 'Signed & Sealed' : 'Link Expired'}</span>
</div></body></html>''';
  }
}
).hasMatch(submittedHash) ||
          !AppState.verifySignatureHash(sigBase64, submittedHash)) {
        res.statusCode = HttpStatus.badRequest;
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode({'error': 'Signature integrity check failed.'}));
        await res.close();
        return;
      }
      try {
        final rawSignature = sigBase64.contains(',')
            ? sigBase64.substring(sigBase64.indexOf(',') + 1)
            : sigBase64;
        final signatureBytes = base64Decode(rawSignature);
        if (signatureBytes.isEmpty ||
            signatureBytes.length < 8 ||
            signatureBytes[0] != 0x89 ||
            signatureBytes[1] != 0x50 ||
            signatureBytes[2] != 0x4E ||
            signatureBytes[3] != 0x47) {
          throw const FormatException('Signature is not a PNG image.');
        }
      } catch (_) {
        res.statusCode = HttpStatus.badRequest;
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode({'error': 'Invalid signature image.'}));
        await res.close();
        return;
      }

      final normalizedType = docType.toLowerCase();
      if (normalizedType != 'invoice' && normalizedType != 'quotation') {
        res.statusCode = HttpStatus.badRequest;
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode({'error': 'Unsupported document type.'}));
        await res.close();
        return;
      }
      final isInvoice = normalizedType == 'invoice';
      final submittedToken = text('shareToken') ?? '';
      final exists = isInvoice
          ? _appState!.invoices.any((i) => i.id == docId)
          : _appState!.quotes.any((q) => q.id == docId);
      if (!exists) {
        res.statusCode = HttpStatus.notFound;
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode({'error': 'Document not found.'}));
        await res.close();
        return;
      }
      if (submittedToken.isEmpty) {
        res.statusCode = HttpStatus.forbidden;
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode({'error': 'A valid review token is required.'}));
        await res.close();
        return;
      }

      // Block submissions against expired, superseded-token, or already-signed links
      if (isInvoice) {
        final inv = _appState!.invoices.where((i) => i.id == docId).firstOrNull;
        if (inv != null) {
          final alreadySigned = (inv.signatureData ?? '').isNotEmpty;
          final expiry = inv.shareTokenExpiry;
          final tokenMismatch = inv.shareToken == null ||
              inv.shareToken!.isEmpty || submittedToken != inv.shareToken;
          if (alreadySigned || tokenMismatch || (expiry != null && DateTime.now().isAfter(expiry))) {
            res.statusCode = HttpStatus.gone;
            res.headers.contentType = ContentType.json;
            res.write(jsonEncode({'error': 'This review link has expired, been replaced, or the document is already signed.'}));
            await res.close();
            return;
          }
        }
      } else {
        final q = _appState!.quotes.where((q) => q.id == docId).firstOrNull;
        if (q != null) {
          final alreadySigned = (q.signatureData ?? '').isNotEmpty;
          final expiry = q.shareTokenExpiry;
          final tokenMismatch = q.shareToken == null ||
              q.shareToken!.isEmpty || submittedToken != q.shareToken;
          if (alreadySigned || tokenMismatch || (expiry != null && DateTime.now().isAfter(expiry))) {
            res.statusCode = HttpStatus.gone;
            res.headers.contentType = ContentType.json;
            res.write(jsonEncode({'error': 'This review link has expired, been replaced, or the document is already signed.'}));
            await res.close();
            return;
          }
        }
      }
      if (exists) {
        final String clientName;
        if (isInvoice) {
          _appState!.markInvoiceSigned(docId, sigBase64, signedAt, meta);
          clientName =
              _appState!.invoices.firstWhere((i) => i.id == docId).clientName;
        } else {
          _appState!.markQuoteSigned(docId, sigBase64, signedAt, meta);
          clientName =
              _appState!.quotes.firstWhere((q) => q.id == docId).clientName;
        }
        _appState!.announceSignatureApplied(clientName, docId, meta);
      }

      final who = meta.signerName ?? 'Client';
      final evidence = <String>[
        if (meta.signerPhone != null) 'WhatsApp ${meta.signerPhone}',
        if (meta.location != null) 'Location ${meta.location}',
        if (meta.device != null) meta.device!,
      ];

      try {
        await NotificationService().showInstantNotification(
          id: docId.hashCode,
          title: exists ? '$docType signed by $who ✍️' : '$docType signature received',
          body: exists
              ? '$who approved $docType #$docId. '
                  '${evidence.isEmpty ? 'PDF updated in QuotiMate.' : '${evidence.join(' · ')}.'}'
              : 'Signature for $docType #$docId arrived but that document is not in this app.',
        );
      } catch (e) {
        debugPrint('Notification notice: $e');
      }

      res.statusCode = HttpStatus.ok;
      res.headers.contentType = ContentType.json;
      res.write(jsonEncode({
        'success': true,
        'applied': exists,
        'docId': docId,
        'docType': docType,
        'message': exists
            ? 'Signature recorded and applied in QuotiMate app.'
            : 'Signature received but $docType #$docId is not open in QuotiMate.',
      }));
      await res.close();
    } catch (e) {
      debugPrint('Error handling sign API: $e');
      res.statusCode = HttpStatus.internalServerError;
      res.headers.contentType = ContentType.json;
      res.write(jsonEncode({'error': e.toString()}));
      await res.close();
    }
  }

  /// A clean "expired / already signed" page shown instead of the signing pad.
  static String _expiredHtml({
    required String docType,
    required String docId,
    required String companyName,
    required bool alreadySigned,
    String? signerName,
    DateTime? signedAt,
  }) {
    final title = alreadySigned ? '✅ Already Signed' : '⏰ Link Expired';
    final detail = alreadySigned
        ? 'This $docType was already signed${signerName != null && signerName.isNotEmpty ? ' by <strong>$signerName</strong>' : ''}${signedAt != null ? ' on ${signedAt.toLocal().toString().substring(0, 16)}' : ''}. No further signatures are accepted.'
        : 'This review link has expired. Please contact $companyName for a fresh link.';
    return '''<!DOCTYPE html><html lang="en"><head>
<meta charset="UTF-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>$title — $docType $docId</title>
<style>body{font-family:sans-serif;background:#0f172a;display:flex;align-items:center;justify-content:center;min-height:100vh;margin:0;}
.card{background:#fff;border-radius:16px;padding:40px 32px;max-width:460px;text-align:center;box-shadow:0 10px 40px rgba(0,0,0,.3);}
h1{font-size:48px;margin:0 0 12px}h2{color:#1E2733;font-size:22px;margin:0 0 16px}
p{color:#475569;line-height:1.6;font-size:15px}
.badge{display:inline-block;padding:6px 16px;border-radius:20px;font-size:13px;font-weight:700;margin-top:20px;}
.signed{background:#d1fae5;color:#065f46}.expired{background:#fef3c7;color:#92400e}</style></head>
<body><div class="card">
<h1>${alreadySigned ? '✅' : '⏰'}</h1>
<h2>$title</h2>
<p>$detail</p>
<p style="font-size:13px;color:#94a3b8;margin-top:12px">$docType #$docId &bull; $companyName</p>
<span class="badge ${alreadySigned ? 'signed' : 'expired'}">${alreadySigned ? 'Signed & Sealed' : 'Link Expired'}</span>
</div></body></html>''';
  }
}
