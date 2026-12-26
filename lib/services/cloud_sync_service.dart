// services/cloud_sync_service.dart — Realtime Cloud Sync Service for QuotiMate
// Synchronizes quotes, invoices, clients, products, tasks, schedules, and quote numbers.

import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import '../models.dart';

enum SyncStatus { offline, syncing, synced, error }

class CloudSyncService extends ChangeNotifier {
  static final CloudSyncService _instance = CloudSyncService._internal();
  factory CloudSyncService() => _instance;
  CloudSyncService._internal();

  bool _isInitialized = false;
  bool _firebaseAvailable = false;
  SyncStatus _status = SyncStatus.offline;
  String _statusMessage = 'Offline';

  SyncStatus get status => _status;
  String get statusMessage => _statusMessage;
  bool get isOnline => _firebaseAvailable && _status == SyncStatus.synced;

  // Stream subscriptions for real-time updates
  StreamSubscription? _quotesSub;
  StreamSubscription? _invoicesSub;
  StreamSubscription? _clientsSub;
  StreamSubscription? _productsSub;
  StreamSubscription? _tasksSub;
  StreamSubscription? _eventsSub;
  StreamSubscription? _projectsSub;
  StreamSubscription? _settingsSub;
  StreamSubscription? _workersSub;

  /// Docs received from each collection since the listeners started, and the
  /// last read error per collection. Firestore rules are evaluated per
  /// collection, so one denied read does not mean the others failed.
  final Map<String, int> _collectionCounts = {};
  final Map<String, String> _collectionErrors = {};

  void _recordCount(String collection, int count) {
    final changed = _collectionCounts[collection] != count ||
        _collectionErrors.containsKey(collection);
    _collectionCounts[collection] = count;
    _collectionErrors.remove(collection);
    if (changed) notifyListeners();
  }

  /// Stores a read failure and reports it once per attempt. A missing Firebase
  /// session is called out separately because it is a sign-in problem, not a
  /// rules problem.
  void _recordError(
    String collection,
    Object error, {
    void Function(String collection, String error)? onSyncError,
  }) {
    final text = FirebaseAuth.instance.currentUser == null
        ? 'Not signed in to Firebase — sign out and sign in again'
        : error.toString();
    _collectionErrors[collection] = text;
    debugPrint('$collection sync error: $error');
    onSyncError?.call(collection, text);
    notifyListeners();
  }

  /// Reports a read/write rejection raised outside a collection listener, such
  /// as the product backfill, so it shows up in the per-area status.
  void noteReadError(String collection, Object error) {
    _recordError(collection, error);
  }

  // Collections references
  CollectionReference? get _quotesCol =>
      _firebaseAvailable ? FirebaseFirestore.instance.collection('quotimate_quotes') : null;
  CollectionReference? get _invoicesCol =>
      _firebaseAvailable ? FirebaseFirestore.instance.collection('quotimate_invoices') : null;
  CollectionReference? get _clientsCol =>
      _firebaseAvailable ? FirebaseFirestore.instance.collection('quotimate_clients') : null;
  CollectionReference? get _productsCol =>
      _firebaseAvailable ? FirebaseFirestore.instance.collection('quotimate_products') : null;
  CollectionReference? get _tasksCol =>
      _firebaseAvailable ? FirebaseFirestore.instance.collection('quotimate_tasks') : null;
  CollectionReference? get _eventsCol =>
      _firebaseAvailable ? FirebaseFirestore.instance.collection('quotimate_events') : null;
  CollectionReference? get _projectsCol =>
      _firebaseAvailable ? FirebaseFirestore.instance.collection('quotimate_projects') : null;
  CollectionReference? get _workersCol =>
      _firebaseAvailable ? FirebaseFirestore.instance.collection('quotimate_workers') : null;
  DocumentReference? get _settingsDoc =>
      _firebaseAvailable ? FirebaseFirestore.instance.collection('quotimate_settings').doc('global') : null;

  Future<void> init() async {
    if (_isInitialized) return;
    _isInitialized = true;

    try {
      if (Firebase.apps.isNotEmpty) {
        _firebaseAvailable = true;
        _setStatus(SyncStatus.synced, 'Cloud Connected');
      } else {
        _setStatus(SyncStatus.offline, 'Local Storage (Cloud Ready)');
      }
    } catch (_) {
      _firebaseAvailable = false;
      _setStatus(SyncStatus.offline, 'Local Storage');
    }
  }

  void _setStatus(SyncStatus s, String msg) {
    _status = s;
    _statusMessage = msg;
    notifyListeners();
  }

  // ── Start Realtime Listeners ───────────────────────────────────────────────
  void startListening({
    required Function(List<Quote>) onQuotesUpdated,
    required Function(List<Invoice>) onInvoicesUpdated,
    required Function(List<Client>) onClientsUpdated,
    required Function(List<Product>) onProductsUpdated,
    required Function(List<AppTask>) onTasksUpdated,
    required Function(List<AppEvent>) onEventsUpdated,
    required Function(List<Project>) onProjectsUpdated,
    required Function(Map<String, dynamic>) onSettingsUpdated,
    Function(List<Worker>)? onWorkersUpdated,
    void Function(String collection, String error)? onSyncError,
  }) {
    if (!_firebaseAvailable) return;
    // Firestore reads are authorised by the live Firebase session, not by the
    // profile cached in prefs. Starting listeners before sign-in made every
    // collection return permission_denied (and only products surfaced it).
    if (FirebaseAuth.instance.currentUser == null) {
      debugPrint('Cloud sync skipped: no Firebase session');
      return;
    }

    // A fresh listen pass re-reads every collection, so old results are stale.
    _collectionCounts.clear();
    _collectionErrors.clear();

    // Listen to Quotes
    _quotesSub?.cancel();
    _quotesSub = _quotesCol?.snapshots(includeMetadataChanges: true).listen((snap) {
      // Do not treat an empty local cache as an authoritative deletion. Wait
      // for the server-backed snapshot before replacing persisted local data.
      if (snap.metadata.isFromCache) return;
      final quotes = snap.docs.map((d) {
        final data = d.data() as Map<String, dynamic>;
        data['id'] = d.id;
        return Quote.fromJson(data);
      }).toList();
      _recordCount('quotations', quotes.length);
      onQuotesUpdated(quotes);
    }, onError: (e) => _recordError('quotations', e, onSyncError: onSyncError));

    // Listen to Invoices
    _invoicesSub?.cancel();
    _invoicesSub = _invoicesCol?.snapshots(includeMetadataChanges: true).listen((snap) {
      // Do not treat an empty local cache as an authoritative deletion. Wait
      // for the server-backed snapshot before replacing persisted local data.
      if (snap.metadata.isFromCache) return;
      final invoices = snap.docs.map((d) {
        final data = d.data() as Map<String, dynamic>;
        data['id'] = d.id;
        return Invoice.fromJson(data);
      }).toList();
      _recordCount('invoices', invoices.length);
      onInvoicesUpdated(invoices);
    }, onError: (e) => _recordError('invoices', e, onSyncError: onSyncError));

    // Listen to Clients
    _clientsSub?.cancel();
    _clientsSub = _clientsCol?.snapshots(includeMetadataChanges: true).listen((snap) {
      // Do not treat an empty local cache as an authoritative deletion. Wait
      // for the server-backed snapshot before replacing persisted local data.
      if (snap.metadata.isFromCache) return;
      final clients = snap.docs.map((d) {
        final data = d.data() as Map<String, dynamic>;
        data['id'] = d.id;
        return Client.fromJson(data);
      }).toList();
      _recordCount('clients', clients.length);
      onClientsUpdated(clients);
    }, onError: (e) => _recordError('clients', e, onSyncError: onSyncError));

    // Listen to Products
    _productsSub?.cancel();
    _productsSub = _productsCol?.snapshots(includeMetadataChanges: true).listen((snap) {
      // Do not treat an empty local cache as an authoritative deletion. Wait
      // for the server-backed snapshot before replacing persisted local data.
      if (snap.metadata.isFromCache) return;
      final products = snap.docs.map((d) {
        final data = d.data() as Map<String, dynamic>;
        data['id'] = d.id;
        return Product.fromJson(data);
      }).toList();
      _recordCount('products', products.length);
      onProductsUpdated(products);
    }, onError: (e) => _recordError('products', e, onSyncError: onSyncError));

    // Listen to Tasks
    _tasksSub?.cancel();
    _tasksSub = _tasksCol?.snapshots(includeMetadataChanges: true).listen((snap) {
      // Do not treat an empty local cache as an authoritative deletion. Wait
      // for the server-backed snapshot before replacing persisted local data.
      if (snap.metadata.isFromCache) return;
      final tasks = snap.docs.map((d) {
        final data = d.data() as Map<String, dynamic>;
        data['id'] = d.id;
        return AppTask.fromJson(data);
      }).toList();
      _recordCount('tasks', tasks.length);
      onTasksUpdated(tasks);
    }, onError: (e) => _recordError('tasks', e, onSyncError: onSyncError));

    // Listen to Events / Schedules
    _eventsSub?.cancel();
    _eventsSub = _eventsCol?.snapshots(includeMetadataChanges: true).listen((snap) {
      // Do not treat an empty local cache as an authoritative deletion. Wait
      // for the server-backed snapshot before replacing persisted local data.
      if (snap.metadata.isFromCache) return;
      final events = snap.docs.map((d) {
        final data = d.data() as Map<String, dynamic>;
        data['id'] = d.id;
        return AppEvent.fromJson(data);
      }).toList();
      _recordCount('schedules', events.length);
      onEventsUpdated(events);
    }, onError: (e) => _recordError('schedules', e, onSyncError: onSyncError));

    // Listen to Projects
    _projectsSub?.cancel();
    _projectsSub = _projectsCol?.snapshots(includeMetadataChanges: true).listen((snap) {
      // Do not treat an empty local cache as an authoritative deletion. Wait
      // for the server-backed snapshot before replacing persisted local data.
      if (snap.metadata.isFromCache) return;
      final projects = snap.docs.map((d) {
        final data = d.data() as Map<String, dynamic>;
        data['id'] = d.id;
        return Project.fromJson(data);
      }).toList();
      _recordCount('projects', projects.length);
      onProjectsUpdated(projects);
    }, onError: (e) => _recordError('projects', e, onSyncError: onSyncError));

    // Listen to Settings & Next Quote Number
    _settingsSub?.cancel();
    _settingsSub = _settingsDoc?.snapshots(includeMetadataChanges: true).listen((snap) {
      // Do not treat an empty local cache as an authoritative deletion. Wait
      // for the server-backed snapshot before replacing persisted local data.
      if (snap.metadata.isFromCache) return;
      _recordCount('settings', snap.exists ? 1 : 0);
      if (snap.exists) {
        final data = snap.data() as Map<String, dynamic>? ?? {};
        onSettingsUpdated(data);
      }
    }, onError: (e) => _recordError('settings', e, onSyncError: onSyncError));

    // Listen to Workers
    if (onWorkersUpdated != null) {
      _workersSub?.cancel();
      _workersSub = _workersCol?.snapshots(includeMetadataChanges: true).listen((snap) {
      // Do not treat an empty local cache as an authoritative deletion. Wait
      // for the server-backed snapshot before replacing persisted local data.
      if (snap.metadata.isFromCache) return;
        final workers = snap.docs.map((d) {
          final data = d.data() as Map<String, dynamic>;
          data['id'] = d.id;
          return Worker.fromJson(data);
        }).toList();
        _recordCount('workers', workers.length);
        onWorkersUpdated(workers);
      }, onError: (e) => _recordError('workers', e, onSyncError: onSyncError));
    }
  }

  /// First-login migration for local/guest data. Existing cloud documents win;
  /// only missing IDs are uploaded, so a new device can preserve its local
  /// work without overwriting records already stored in the workspace.
  Future<void> migrateLocalDataToCloud({
    required List<Quote> quotes,
    required List<Invoice> invoices,
    required List<Client> clients,
    required List<Product> products,
    required List<AppTask> tasks,
    required List<AppEvent> events,
    required List<Project> projects,
    required List<Worker> workers,
    required Map<String, dynamic> settings,
  }) async {
    if (!_firebaseAvailable || FirebaseAuth.instance.currentUser == null) {
      throw StateError('A live Firebase session is required for local-data migration.');
    }

    Future<void> uploadMissing<T>(
      CollectionReference? collection,
      List<T> records,
      String Function(T) idOf,
      Map<String, dynamic> Function(T) encode,
    ) async {
      if (collection == null || records.isEmpty) return;
      final remote = await collection.get(
        const GetOptions(source: Source.server),
      );
      final existingIds = remote.docs.map((doc) => doc.id).toSet();
      final missing = records.where((record) => !existingIds.contains(idOf(record))).toList();
      for (var offset = 0; offset < missing.length; offset += 450) {
        final batch = FirebaseFirestore.instance.batch();
        final end = (offset + 450 < missing.length) ? offset + 450 : missing.length;
        for (final record in missing.sublist(offset, end)) {
          batch.set(collection.doc(idOf(record)), encode(record));
        }
        await batch.commit();
      }
    }

    await uploadMissing<Quote>(_quotesCol, quotes, (v) => v.id, (v) => v.toJson());
    await uploadMissing<Invoice>(_invoicesCol, invoices, (v) => v.id, (v) => v.toJson());
    await uploadMissing<Client>(_clientsCol, clients, (v) => v.id, (v) => v.toJson());
    await uploadMissing<Product>(_productsCol, products, (v) => v.id, (v) => v.toJson());
    await uploadMissing<AppTask>(_tasksCol, tasks, (v) => v.id, (v) => v.toJson());
    await uploadMissing<AppEvent>(_eventsCol, events, (v) => v.id, (v) => v.toJson());
    await uploadMissing<Project>(_projectsCol, projects, (v) => v.id, (v) => v.toJson());
    await uploadMissing<Worker>(_workersCol, workers, (v) => v.id, (v) => v.toJson());

    final settingsRef = _settingsDoc;
    if (settingsRef != null) {
      final remoteSettings = await settingsRef.get(
        const GetOptions(source: Source.server),
      );
      if (!remoteSettings.exists) {
        await settingsRef.set(settings);
      }
    }
  }

  // ── Sync Operations ────────────────────────────────────────────────────────
  Future<void> saveQuote(Quote quote) async {
    if (!_firebaseAvailable) return;
    try {
      _setStatus(SyncStatus.syncing, 'Syncing Quote...');
      await _quotesCol?.doc(quote.id).set(quote.toJson(), SetOptions(merge: true));
      _setStatus(SyncStatus.synced, 'Cloud Synced');
    } catch (e) {
      debugPrint('Save Quote error: $e');
      _setStatus(SyncStatus.error, 'Sync Error');
    }
  }

  /// Writes the updated quote AND explicitly deletes stale signature fields in
  /// Firestore so reopening a quote for re-signing never pulls back the old
  /// signature on the next snapshot or sync check.
  Future<void> clearQuoteSignatureInCloud(Quote quote) async {
    if (!_firebaseAvailable) return;
    try {
      _setStatus(SyncStatus.syncing, 'Reopening Quote...');
      final payload = <String, dynamic>{
        ...quote.toJson(),
        'signatureData': FieldValue.delete(),
        'signatureHash': FieldValue.delete(),
        'signedAt': FieldValue.delete(),
        'signerName': FieldValue.delete(),
        'signerPhone': FieldValue.delete(),
        'signerDevice': FieldValue.delete(),
        'signerAppVersion': FieldValue.delete(),
        'signerLocation': FieldValue.delete(),
      };
      await _quotesCol?.doc(quote.id).set(payload, SetOptions(merge: true));
      _setStatus(SyncStatus.synced, 'Cloud Synced');
    } catch (e) {
      debugPrint('Clear Quote Signature error: $e');
      _setStatus(SyncStatus.error, 'Sync Error');
    }
  }

  Future<void> deleteQuote(String quoteId) async {
    if (!_firebaseAvailable) return;
    try {
      await _quotesCol?.doc(quoteId).delete();
    } catch (e) {
      debugPrint('Delete Quote error: $e');
    }
  }

  Future<Map<String, dynamic>?> fetchQuoteFromCloud(String quoteId) async {
    if (!_firebaseAvailable) return null;
    try {
      final doc = await _quotesCol?.doc(quoteId).get();
      if (doc != null && doc.exists) {
        final data = doc.data() as Map<String, dynamic>?;
        if (data != null) {
          data['id'] = doc.id;
          return data;
        }
      }
    } catch (e) {
      debugPrint('Fetch Quote error: $e');
    }
    return null;
  }

  Future<void> saveInvoice(Invoice invoice) async {
    if (!_firebaseAvailable) return;
    try {
      _setStatus(SyncStatus.syncing, 'Syncing Invoice...');
      await _invoicesCol?.doc(invoice.id).set(invoice.toJson(), SetOptions(merge: true));
      _setStatus(SyncStatus.synced, 'Cloud Synced');
    } catch (e) {
      debugPrint('Save Invoice error: $e');
      _setStatus(SyncStatus.error, 'Sync Error');
    }
  }

  Future<void> deleteInvoice(String invoiceId) async {
    if (!_firebaseAvailable) return;
    try {
      await _invoicesCol?.doc(invoiceId).delete();
    } catch (e) {
      debugPrint('Delete Invoice error: $e');
    }
  }

  Future<Map<String, dynamic>?> fetchInvoiceFromCloud(String invoiceId) async {
    if (!_firebaseAvailable) return null;
    try {
      final doc = await _invoicesCol?.doc(invoiceId).get();
      if (doc != null && doc.exists) {
        final data = doc.data() as Map<String, dynamic>?;
        if (data != null) {
          data['id'] = doc.id;
          return data;
        }
      }
    } catch (e) {
      debugPrint('Fetch Invoice error: $e');
    }
    return null;
  }

  Future<void> saveClient(Client client) async {
    if (!_firebaseAvailable) return;
    try {
      await _clientsCol?.doc(client.id).set(client.toJson(), SetOptions(merge: true));
    } catch (e) {
      debugPrint('Save Client error: $e');
    }
  }

  Future<void> deleteClient(String clientId) async {
    if (!_firebaseAvailable) return;
    try {
      await _clientsCol?.doc(clientId).delete();
    } catch (e) {
      debugPrint('Delete Client error: $e');
    }
  }

  /// Legacy demo product ids (Website Design / Logo Design / SEO Package) that
  /// were seeded by mistake in earlier versions and must not live in the cloud.
  static const _legacyProductIds = {'p1', 'p2', 'p3'};

  /// Uploads any local products whose ids don't exist yet in the cloud collection,
  /// and removes legacy demo products from the cloud.
  /// Returns the number of products uploaded.
  Future<int> ensureProductsInCloud(List<Product> localProducts) async {
    if (!_firebaseAvailable) return 0;
    final snapshot = await _productsCol?.get();
    final existingIds = snapshot?.docs.map((d) => d.id).toSet() ?? <String>{};

    // Purge legacy demo docs that are no longer part of the local catalogue
    final legacyDocs = snapshot?.docs
            .where((d) => _legacyProductIds.contains(d.id) && !localProducts.any((p) => p.id == d.id))
            .toList() ??
        const [];
    if (legacyDocs.isNotEmpty) {
      final purge = FirebaseFirestore.instance.batch();
      for (final d in legacyDocs) {
        purge.delete(_productsCol!.doc(d.id));
      }
      await purge.commit();
      debugPrint('Purged ${legacyDocs.length} legacy demo products from cloud');
    }

    final missing = localProducts.where((p) => !existingIds.contains(p.id)).toList();
    if (missing.isEmpty) return 0;
    final batch = FirebaseFirestore.instance.batch();
    for (final p in missing) {
      batch.set(_productsCol!.doc(p.id), p.toJson(), SetOptions(merge: true));
    }
    await batch.commit();
    debugPrint('Uploaded ${missing.length} products to cloud');
    return missing.length;
  }

  Future<void> saveProduct(Product product) async {
    if (!_firebaseAvailable) return;
    try {
      await _productsCol?.doc(product.id).set(product.toJson(), SetOptions(merge: true));
    } catch (e) {
      debugPrint('Save Product error: $e');
    }
  }

  Future<void> deleteProduct(String productId) async {
    if (!_firebaseAvailable) return;
    try {
      await _productsCol?.doc(productId).delete();
    } catch (e) {
      debugPrint('Delete Product error: $e');
    }
  }

  Future<void> saveTask(AppTask task) async {
    if (!_firebaseAvailable) return;
    try {
      await _tasksCol?.doc(task.id).set(task.toJson(), SetOptions(merge: true));
    } catch (e) {
      debugPrint('Save Task error: $e');
    }
  }

  Future<void> deleteTask(String taskId) async {
    if (!_firebaseAvailable) return;
    try {
      await _tasksCol?.doc(taskId).delete();
    } catch (e) {
      debugPrint('Delete Task error: $e');
    }
  }

  Future<void> saveEvent(AppEvent event) async {
    if (!_firebaseAvailable) return;
    try {
      await _eventsCol?.doc(event.id).set(event.toJson(), SetOptions(merge: true));
    } catch (e) {
      debugPrint('Save Event error: $e');
    }
  }

  Future<void> deleteEvent(String eventId) async {
    if (!_firebaseAvailable) return;
    try {
      await _eventsCol?.doc(eventId).delete();
    } catch (e) {
      debugPrint('Delete Event error: $e');
    }
  }

  Future<void> saveSettings(Map<String, dynamic> settingsMap) async {
    if (!_firebaseAvailable) return;
    try {
      await _settingsDoc?.set(settingsMap, SetOptions(merge: true));
    } catch (e) {
      debugPrint('Save Settings error: $e');
    }
  }

  // Atomically increment and get the next sequential quote number in cloud
  Future<int> getAndIncrementNextQuoteNumber(int currentFallback) async {
    if (!_firebaseAvailable) return currentFallback;
    try {
      final docRef = _settingsDoc;
      if (docRef == null) return currentFallback;

      return await FirebaseFirestore.instance.runTransaction<int>((tx) async {
        final snapshot = await tx.get(docRef);
        int stored = currentFallback;
        if (snapshot.exists) {
          final data = snapshot.data() as Map<String, dynamic>?;
          stored = data?['nextQuoteNumber'] as int? ?? currentFallback;
        }
        // Never hand out a number below what this device already knows about,
        // otherwise a stale cloud counter would re-issue existing numbers.
        final nextNum = stored > currentFallback ? stored : currentFallback;
        tx.set(docRef, {'nextQuoteNumber': nextNum + 1}, SetOptions(merge: true));
        return nextNum;
      });
    } catch (e) {
      debugPrint('Increment quote number error: $e');
      return currentFallback;
    }
  }

  Future<void> saveWorker(Worker worker) async {
    if (!_firebaseAvailable) return;
    try {
      await _workersCol?.doc(worker.id).set(worker.toJson(), SetOptions(merge: true));
    } catch (e) {
      debugPrint('Save Worker error: $e');
    }
  }

  Future<void> deleteWorker(String workerId) async {
    if (!_firebaseAvailable) return;
    try {
      await _workersCol?.doc(workerId).delete();
    } catch (e) {
      debugPrint('Delete Worker error: $e');
    }
  }

  Future<void> saveProject(Project project) async {
    if (!_firebaseAvailable) return;
    try {
      await _projectsCol?.doc(project.id).set(project.toJson(), SetOptions(merge: true));
    } catch (e) {
      debugPrint('Save Project error: $e');
    }
  }

  Future<void> deleteProject(String projectId) async {
    if (!_firebaseAvailable) return;
    try {
      await _projectsCol?.doc(projectId).delete();
    } catch (e) {
      debugPrint('Delete Project error: $e');
    }
  }

  void stopListening() {
    _quotesSub?.cancel();
    _invoicesSub?.cancel();
    _clientsSub?.cancel();
    _productsSub?.cancel();
    _tasksSub?.cancel();
    _eventsSub?.cancel();
    _projectsSub?.cancel();
    _settingsSub?.cancel();
    _workersSub?.cancel();
    _collectionCounts.clear();
    _collectionErrors.clear();
    notifyListeners();
  }

  @override
  void dispose() {
    stopListening();
    super.dispose();
  }
}
