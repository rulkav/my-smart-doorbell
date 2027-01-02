import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:material_ui/material_ui.dart';
import 'package:my_smart_door_bell/common/di/injector_module.dart';
import 'package:my_smart_door_bell/common/router.dart';
import 'package:my_smart_door_bell/features/doorbell/history/models/local_receiver_settings.dart';
import 'package:my_smart_door_bell/features/doorbell/history/services/local_receiver_client.dart';
import 'package:my_smart_door_bell/features/doorbell/home/models/camera_catalog.dart';
import 'package:my_smart_door_bell/features/doorbell/home/services/camera_catalog_service.dart';
import 'package:my_smart_door_bell/features/doorbell/home/services/camera_selection_store.dart';

final ringMessengerKey = GlobalKey<ScaffoldMessengerState>();

/// FCM client values are supplied by the app owner at build time.
class RingNotifications with WidgetsBindingObserver {
  RingNotifications._();
  static final instance = RingNotifications._();
  static const _channelId = 'doorbell_ring';
  static const _deviceIdKey = 'ring_push_device_id';
  static const _storage = FlutterSecureStorage();
  static const _firebaseApiKey = String.fromEnvironment('FIREBASE_API_KEY');
  static const _firebaseAppId = String.fromEnvironment('FIREBASE_APP_ID');
  static const _firebaseSenderId = String.fromEnvironment('FIREBASE_SENDER_ID');
  static const _firebaseProjectId = String.fromEnvironment(
    'FIREBASE_PROJECT_ID',
  );
  final _local = FlutterLocalNotificationsPlugin();
  final _receiver = LocalReceiverClient();
  StreamSubscription<RemoteMessage>? _foreground;
  StreamSubscription<RemoteMessage>? _opened;
  StreamSubscription<String>? _tokenChanges;
  final Set<String> _seenEvents = {};
  bool _started = false;
  bool _opening = false;
  String? _lastOpened;
  String? _fid;

  Future<void> start() async {
    if (_started || kIsWeb || (!Platform.isAndroid && !Platform.isIOS)) {
      return;
    }
    _started = true;
    if ([
      _firebaseApiKey,
      _firebaseAppId,
      _firebaseSenderId,
      _firebaseProjectId,
    ].any((value) => value.isEmpty)) {
      return;
    }
    try {
      await Firebase.initializeApp(
        options: const FirebaseOptions(
          apiKey: _firebaseApiKey,
          appId: _firebaseAppId,
          messagingSenderId: _firebaseSenderId,
          projectId: _firebaseProjectId,
        ),
      );
      await _local.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('@mipmap/ic_launcher'),
          iOS: DarwinInitializationSettings(
            requestAlertPermission: false,
            requestBadgePermission: false,
            requestSoundPermission: false,
          ),
        ),
        onDidReceiveNotificationResponse: (response) {
          final payload = response.payload;
          if (payload == null) {
            return;
          }
          try {
            unawaited(
              _open(Map<String, dynamic>.from(jsonDecode(payload) as Map)),
            );
          } on FormatException {
            // Ignore malformed launch payloads.
          }
        },
      );
      if (Platform.isAndroid) {
        await _local
            .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin
            >()
            ?.createNotificationChannel(
              const AndroidNotificationChannel(
                _channelId,
                'Doorbell calls',
                description: 'Physical doorbell button presses',
                importance: Importance.max,
                playSound: true,
                enableVibration: true,
              ),
            );
      }
      final messaging = FirebaseMessaging.instance;
      await messaging.requestPermission(alert: true, badge: true, sound: true);
      _foreground = FirebaseMessaging.onMessage.listen((message) {
        unawaited(_showForeground(message));
      });
      _opened = FirebaseMessaging.onMessageOpenedApp.listen((message) {
        unawaited(_open(message.data));
      });
      _tokenChanges = messaging.onRegistered.listen((fid) {
        _fid = fid;
        unawaited(_register(fid));
      });
      WidgetsBinding.instance.addObserver(this);
      final launch = await _local.getNotificationAppLaunchDetails();
      final payload = launch?.notificationResponse?.payload;
      if (launch?.didNotificationLaunchApp == true && payload != null) {
        try {
          await _open(Map<String, dynamic>.from(jsonDecode(payload) as Map));
        } on FormatException {
          // Ignore malformed launch payloads.
        }
      }
      final initial = await messaging.getInitialMessage();
      if (initial != null) {
        await _open(initial.data);
      }
      await syncRegistration();
    } on Object {
      // Firebase configuration or notification services are unavailable.
      // Recording and camera preview remain usable.
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(syncRegistration());
    }
  }

  Future<void> syncRegistration() async {
    if (Firebase.apps.isEmpty) {
      return;
    }
    try {
      if (_fid != null) {
        await _register(_fid!);
      } else {
        await FirebaseMessaging.instance.register();
      }
    } on Object {
      // The next launch, resume, or token rotation retries registration.
    }
  }

  Future<String> _deviceId() async {
    final saved = await _storage.read(key: _deviceIdKey);
    if (saved != null) {
      return saved;
    }
    final random = Random.secure();
    final id = base64Url.encode(
      List<int>.generate(24, (_) => random.nextInt(256)),
    );
    await _storage.write(key: _deviceIdKey, value: id);
    return id;
  }

  Future<void> _register(String fid) async {
    CameraCatalog? catalog;
    try {
      catalog = await CameraCatalogService().load();
    } on Object {
      return;
    }
    final authorized =
        catalog?.devices.map((device) => device.cameraId).toSet() ?? <String>{};
    final settings = await _receiver.allSettings();
    final groups = <String, List<LocalReceiverSettings>>{};
    for (final setting in settings) {
      if (!setting.isConfigured || setting.cameraId.isEmpty) {
        continue;
      }
      groups
          .putIfAbsent('${setting.url}\n${setting.token}', () => [])
          .add(setting);
    }
    final deviceId = await _deviceId();
    for (final group in groups.values) {
      try {
        final cameraIds = group
            .map((setting) => setting.cameraId)
            .where(authorized.contains)
            .toList();
        if (cameraIds.isEmpty) {
          await _receiver.unregisterPushDevice(group.first, deviceId);
          continue;
        }
        await _receiver.registerPushDevice(
          group.first,
          deviceId: deviceId,
          fid: fid,
          cameraIds: cameraIds,
        );
      } on Object {
        // Retry on resume or token refresh.
      }
    }
  }

  Future<void> _showForeground(RemoteMessage message) async {
    final data = message.data;
    if (data['eventType'] != 'ring' ||
        data['eventId'] is! String ||
        (data['eventId'] as String).isEmpty ||
        data['cameraId'] is! String ||
        (data['cameraId'] as String).isEmpty) {
      return;
    }
    final id = data['eventId'] as String;
    if (!_seenEvents.add(id)) {
      return;
    }
    if (_seenEvents.length > 100) {
      _seenEvents.remove(_seenEvents.first);
    }
    await _local.show(
      id: id.hashCode & 0x7fffffff,
      title: (data['cameraName'] as String?)?.isNotEmpty == true
          ? data['cameraName'] as String
          : 'Doorbell',
      body: 'Someone is at your door.',
      notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails(
          _channelId,
          'Doorbell calls',
          channelDescription: 'Physical doorbell button presses',
          importance: Importance.max,
          priority: Priority.high,
          playSound: true,
          enableVibration: true,
        ),
        iOS: DarwinNotificationDetails(presentAlert: true, presentSound: true),
      ),
      payload: jsonEncode(data),
    );
  }

  Future<void> _open(Map<String, dynamic> data) async {
    if (_opening || data['eventType'] != 'ring') {
      return;
    }
    final cameraId = data['cameraId'];
    final eventId = data['eventId'];
    if (cameraId is! String || eventId is! String || eventId == _lastOpened) {
      return;
    }
    _opening = true;
    try {
      final catalog = await CameraCatalogService().load();
      if (catalog == null) {
        throw StateError('Sign in to view the doorbell.');
      }
      final matches = catalog.devices.where(
        (device) => device.cameraId == cameraId,
      );
      if (matches.isEmpty) {
        throw StateError('This doorbell is not available to this account.');
      }
      InjectorModule.locator<CameraSelectionStore>().select(
        CameraSelection(catalog: catalog, device: matches.first),
      );
      _lastOpened = eventId;
      goRouter.go(doorbellRoute);
    } on Object {
      goRouter.go(homeRoute);
      ringMessengerKey.currentState?.showSnackBar(
        const SnackBar(
          content: Text(
            'Doorbell unavailable. Check your connection and retry.',
          ),
        ),
      );
    } finally {
      _opening = false;
    }
  }

  Future<void> stop() async {
    WidgetsBinding.instance.removeObserver(this);
    await _foreground?.cancel();
    await _opened?.cancel();
    await _tokenChanges?.cancel();
    _started = false;
  }
}
