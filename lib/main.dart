import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:excel/excel.dart' as xl;
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import 'sync.dart';

import 'package:flutter/foundation.dart' show compute;
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

const String kApiBase =
    'https://jqe6yypbrvrp4lpoqu3x2bwnqy0nyyaa.lambda-url.ap-south-1.on.aws';
const String kCdnBase = 'https://d3opuiwahec5k1.cloudfront.net';
const String kDefaultHostel = 'SRM_IST_MAIN';
final ValueNotifier<ThemeMode> appThemeMode = ValueNotifier(ThemeMode.system);
final GlobalKey<ThemeRevealHostState> themeRevealKey =
    GlobalKey<ThemeRevealHostState>();

void toggleThemeWithReveal(BuildContext context, Offset origin) {
  final isDark = _isDarkTheme(context);
  final nextMode = isDark ? ThemeMode.light : ThemeMode.dark;
  final reveal = themeRevealKey.currentState;
  if (reveal != null) {
    reveal.toggle(origin, nextMode);
  } else {
    appThemeMode.value = nextMode;
  }
}

bool _isDarkTheme(BuildContext context) {
  final mode = appThemeMode.value;
  if (mode == ThemeMode.system) {
    return MediaQuery.platformBrightnessOf(context) == Brightness.dark;
  }
  return mode == ThemeMode.dark;
}

const AndroidNotificationChannel kNoticesChannel = AndroidNotificationChannel(
  'hostel_notices_channel',
  'Hostel Notices',
  description: 'High-priority drop-down alerts for hostel mess notices',
  importance: Importance.max,
  playSound: true,
  enableVibration: true,
);

final FlutterLocalNotificationsPlugin _localNotifications =
    FlutterLocalNotificationsPlugin();

void Function(String event)? _onNotificationTap;

Future<void> _initLocalNotifications() async {
  const androidInit = AndroidInitializationSettings('ic_notification');
  await _localNotifications.initialize(
    settings: const InitializationSettings(android: androidInit),
    onDidReceiveNotificationResponse: (resp) {
      final payload = resp.payload;
      if (payload != null && payload.isNotEmpty) {
        _onNotificationTap?.call(payload);
      }
    },
  );
  await _localNotifications
      .resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >()
      ?.createNotificationChannel(kNoticesChannel);
}

@pragma('vm:entry-point')
Future<void> _firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  await Firebase.initializeApp();
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Color(0xFF1E293B),
      statusBarIconBrightness: Brightness.light,
      statusBarBrightness: Brightness.dark,
      systemNavigationBarColor: Color(0xFF1E293B),
      systemNavigationBarDividerColor: Color(0xFF334155),
      systemNavigationBarIconBrightness: Brightness.light,
    ),
  );
  ErrorWidget.builder = (FlutterErrorDetails details) {
    debugPrint('UI Error: ${details.exceptionAsString()}');
    return const Material(
      color: Color(0xFF1F1F1F),
      child: Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'Something went wrong. Please go back and try again.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Color(0xFFE5E7EB), fontSize: 15),
          ),
        ),
      ),
    );
  };
  await Firebase.initializeApp();
  await _initLocalNotifications();
  FirebaseMessaging.onBackgroundMessage(_firebaseMessagingBackgroundHandler);
  final prefs = await SharedPreferences.getInstance();
  appThemeMode.value = switch (prefs.getString('themeMode')) {
    'dark' => ThemeMode.dark,
    'light' => ThemeMode.light,
    _ => ThemeMode.system,
  };
  appThemeMode.addListener(
    () => unawaited(prefs.setString('themeMode', appThemeMode.value.name)),
  );
  final savedNetId = prefs.getString('session_net_id');
  final savedRole = prefs.getString('session_role');
  final savedHostel = prefs.getString('session_hostel_id') ?? kDefaultHostel;
  if (savedNetId != null) _snapshots.begin(prefs, savedNetId, savedHostel);
  runApp(
    HostelApp(
      initialNetId: savedNetId,
      initialRole: savedRole,
      initialHostelId: savedHostel,
    ),
  );
}

Widget _portalForRole(String role, String netId, String hostelId) {
  switch (role) {
    case 'mess_admin':
      return MessAdminPortal(netId: netId, hostelId: hostelId);
    case 'counter':
      return CounterPortal(netId: netId, hostelId: hostelId);
    case 'super_admin':
      return SuperAdminPortal(netId: netId, hostelId: hostelId);
    default:
      return StudentPortal(netId: netId, hostelId: hostelId);
  }
}

class HostelApp extends StatelessWidget {
  const HostelApp({
    super.key,
    this.initialNetId,
    this.initialRole,
    this.initialHostelId = kDefaultHostel,
  });

  final String? initialNetId;
  final String? initialRole;
  final String initialHostelId;

  @override
  Widget build(BuildContext context) {
    final fluentDark = fluent.FluentThemeData(
      brightness: Brightness.dark,
      accentColor: fluent.Colors.blue,
      scaffoldBackgroundColor: const Color(0xFF1F1F1F),
    );
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: appThemeMode,
      builder: (context, mode, _) => MaterialApp(
        title: 'Hostel Mess',
        debugShowCheckedModeBanner: false,
        themeMode: mode,
        theme: ThemeData(
          useMaterial3: true,
          brightness: Brightness.light,
          fontFamily: 'Roboto',
          scaffoldBackgroundColor: const Color(0xfff5f5f5),
          appBarTheme: const AppBarTheme(
            backgroundColor: Colors.white,
            surfaceTintColor: Colors.transparent,
            centerTitle: false,
            titleTextStyle: TextStyle(
              color: Color(0xff242424),
              fontSize: 20,
              fontWeight: FontWeight.w600,
            ),
          ),
          cardTheme: CardThemeData(
            color: Colors.white,
            elevation: 0,
            margin: EdgeInsets.zero,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
              side: const BorderSide(color: Color(0xffe0e0e0)),
            ),
          ),
          inputDecorationTheme: const InputDecorationTheme(
            filled: true,
            fillColor: Colors.white,
            enabledBorder: OutlineInputBorder(
              borderSide: BorderSide(color: Color(0xffbdbdbd)),
            ),
          ),
          colorScheme: const ColorScheme.light(primary: Color(0xFF0078D4)),
        ),
        localizationsDelegates: const [
          fluent.FluentLocalizations.delegate,
          DefaultMaterialLocalizations.delegate,
          DefaultWidgetsLocalizations.delegate,
        ],
        darkTheme: ThemeData(
          useMaterial3: true,
          brightness: Brightness.dark,
          fontFamily: 'Roboto',
          scaffoldBackgroundColor: const Color(0xFF1F1F1F),
          colorScheme: const ColorScheme.dark(
            primary: Color(0xFF0078D4),
            surface: Color(0xFF292929),
            outline: Color(0xFF3D3D3D),
          ),
          appBarTheme: const AppBarTheme(
            backgroundColor: Color(0xFF242424),
            foregroundColor: Color(0xFFFFFFFF),
            elevation: 0,
          ),
          cardTheme: CardThemeData(
            color: const Color(0xFF292929),
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
              side: const BorderSide(color: Color(0xFF3D3D3D)),
            ),
          ),
          inputDecorationTheme: InputDecorationTheme(
            filled: true,
            fillColor: const Color(0xFF292929),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(6),
              borderSide: const BorderSide(color: Color(0xFF3D3D3D)),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(6),
              borderSide: const BorderSide(color: Color(0xFF3D3D3D)),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(6),
              borderSide: const BorderSide(
                color: Color(0xFF0078D4),
                width: 1.5,
              ),
            ),
          ),
          elevatedButtonTheme: ElevatedButtonThemeData(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF0078D4),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(6),
              ),
            ),
          ),
        ),
        builder: (context, child) {
          final mq = MediaQuery.of(context);
          const strip = BoxDecoration(color: Color(0xFF0078D4));
          return ThemeRevealHost(
            key: themeRevealKey,
            child: fluent.FluentTheme(
              data: Theme.of(context).brightness == Brightness.dark
                  ? fluentDark
                  : fluent.FluentThemeData(
                      brightness: Brightness.light,
                      accentColor: fluent.Colors.blue,
                    ),
              child: Column(
                children: [
                  Container(
                    width: double.infinity,
                    height: mq.padding.top,
                    decoration: strip,
                  ),
                  Expanded(
                    child: MediaQuery(
                      data: mq.copyWith(
                        padding: mq.padding.copyWith(top: 0, bottom: 0),
                      ),
                      child: child ?? const SizedBox.shrink(),
                    ),
                  ),
                  Container(
                    width: double.infinity,
                    height: mq.padding.bottom,
                    decoration: strip,
                  ),
                ],
              ),
            ),
          );
        },
        home:
            (initialNetId != null &&
                initialNetId!.isNotEmpty &&
                initialRole != null &&
                initialRole!.isNotEmpty)
            ? _portalForRole(initialRole!, initialNetId!, initialHostelId)
            : const LoginScreen(),
      ),
    );
  }
}

final HttpClient _sharedHttpClient = HttpClient()
  ..connectionTimeout = const Duration(seconds: 5)
  ..idleTimeout = const Duration(seconds: 40)
  ..maxConnectionsPerHost = 6;

final _snapshots = SnapshotStore(
  (path, tag) => _httpJson('$kCdnBase/$path.json', etag: tag),
);

Future<Json> _httpJson(
  String url, {
  String method = 'GET',
  Json? body,
  String? etag,
}) async {
  HttpClientRequest? request;
  final limit = Duration(
    seconds: method == 'GET'
        ? 7
        : url.endsWith('/close')
        ? 60
        : 15,
  );
  return _request(
    url,
    method: method,
    body: body,
    etag: etag,
    started: (req) => request = req,
  ).timeout(
    limit,
    onTimeout: () {
      request?.abort();
      return {
        '_status': 0,
        'error': 'Connection timed out. Check the latest status.',
      };
    },
  );
}

Future<Map<String, dynamic>> _request(
  String url, {
  String method = 'GET',
  Map<String, dynamic>? body,
  String? etag,
  required void Function(HttpClientRequest) started,
  int attempt = 0,
}) async {
  try {
    final uri = Uri.parse(url);
    final req = await _sharedHttpClient.openUrl(method, uri);
    started(req);
    if (etag != null) req.headers.set(HttpHeaders.ifNoneMatchHeader, etag);
    req.headers.set('Accept', 'application/json');
    if (body != null) {
      req.headers.set('Content-Type', 'application/json');
      req.add(utf8.encode(jsonEncode(body)));
    }
    final resp = await req.close();
    final text = await resp.transform(utf8.decoder).join();
    final decoded = text.isNotEmpty ? jsonDecode(text) : <String, dynamic>{};
    if (decoded is Map<String, dynamic>) {
      return {
        ...decoded,
        '_status': resp.statusCode,
        '_etag': resp.headers.value('etag'),
      };
    }
    return {'_status': resp.statusCode, 'data': decoded};
  } on SocketException {
    if (attempt == 0) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
      return _request(
        url,
        method: method,
        body: body,
        etag: etag,
        started: started,
        attempt: 1,
      );
    }
    return {
      '_status': 0,
      'error': 'Network connection failed. Check your internet and try again.',
    };
  } on HttpException {
    if (attempt == 0) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
      return _request(
        url,
        method: method,
        body: body,
        etag: etag,
        started: started,
        attempt: 1,
      );
    }
    return {
      '_status': 0,
      'error': 'Connection was interrupted. Please try again.',
    };
  } catch (_) {
    return {
      '_status': 0,
      'error': 'Unable to connect. Please try again.',
    };
  }
}

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _netIdController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _loading = false;
  String? _error;

  @override
  void dispose() {
    _netIdController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _login() async {
    if (_loading) return;
    final netId = _netIdController.text.trim();
    final password = _passwordController.text;
    if (netId.isEmpty || password.isEmpty) {
      setState(() => _error = 'Enter NetID and password');
      return;
    }

    setState(() {
      _loading = true;
      _error = null;
    });

    final res = await _httpJson(
      '$kApiBase/auth/login',
      method: 'POST',
      body: {'net_id': netId, 'password': password},
    );

    if (!mounted) return;
    setState(() => _loading = false);

    if (res['_status'] != 200 || res['ok'] != true) {
      final status = res['_status'] as int? ?? 0;
      setState(
        () => _error = (status == 0 || status >= 500)
            ? 'Please try logging in again.'
            : (res['error']?.toString() ?? 'Invalid NetID or password'),
      );
      return;
    }

    final role = (res['role'] ?? 'student').toString();
    final hostelId = (res['hostel_id'] ?? kDefaultHostel).toString();
    final userNetId = (res['net_id'] ?? netId).toString();

    final prefs = await SharedPreferences.getInstance();
    _snapshots.begin(prefs, userNetId, hostelId);
    await prefs.setString('session_net_id', userNetId);
    await prefs.setString('session_role', role);
    await prefs.setString('session_hostel_id', hostelId);
    if (res['profile'] is Map<String, dynamic>) {
      await prefs.setString(
        'session_profile_$userNetId',
        jsonEncode(res['profile']),
      );
    }

    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => _portalForRole(role, userNetId, hostelId),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Image.asset(
                        'assets/brand_logo.png',
                        width: 56,
                        height: 56,
                        fit: BoxFit.contain,
                      ),
                      const SizedBox(width: 12),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Image.asset(
                            'assets/h360_wordmark_${_isDarkTheme(context) ? 'dark' : 'light'}.png',
                            height: 26,
                            fit: BoxFit.contain,
                          ),
                          const SizedBox(height: 1),
                          Text(
                            'Hostel Mess',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: _isDarkTheme(context)
                                  ? const Color(0xFFB5B5BD)
                                  : const Color(0xFF475569),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 36),
                  const Text(
                    'Sign in',
                    style: TextStyle(
                      fontSize: 30,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -.8,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Use your campus NetID and password.',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 24),
                  TextField(
                    controller: _netIdController,
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(
                      labelText: 'NetID',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: _passwordController,
                    obscureText: true,
                    onSubmitted: (_) => _login(),
                    decoration: const InputDecoration(
                      labelText: 'Password',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Text(_error!, style: const TextStyle(color: Colors.red)),
                  ],
                  const SizedBox(height: 24),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      minimumSize: const Size.fromHeight(48),
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(6),
                      ),
                      backgroundColor: const Color(0xff0f6cbd),
                      foregroundColor: Colors.white,
                    ),
                    onPressed: _loading ? null : _login,
                    child: _loading
                        ? const SizedBox(
                            height: 18,
                            width: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Text('Sign in'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> _logout(BuildContext context) async {
  final prefs = await SharedPreferences.getInstance();
  _snapshots.reset();
  await prefs.remove('session_net_id');
  await prefs.remove('session_role');
  await prefs.remove('session_hostel_id');
  if (!context.mounted) return;
  Navigator.of(context)
      .pushReplacement(MaterialPageRoute(builder: (_) => const LoginScreen()));
}

String _currentMealByTime() {
  final now = DateTime.now();
  final mins = now.hour * 60 + now.minute;
  if (mins <= 9 * 60 + 30) return 'breakfast';
  if (mins <= 14 * 60 + 15) return 'lunch';
  if (mins <= 17 * 60 + 30) return 'snacks';
  return 'dinner';
}

/// Returns (displayLabel, diet) where diet is 'veg' | 'egg' | 'nonveg'.
(String, String) _parseDiet(String raw) {
  final t = raw.trim();
  if (t.startsWith('[EGG]')) return (t.substring(5).trim(), 'egg');
  if (t.startsWith('[NV]')) return (t.substring(4).trim(), 'nonveg');
  if (t.startsWith('[VEG]')) return (t.substring(5).trim(), 'veg');
  final s = t.toLowerCase();
  if (s.contains('chicken') ||
      s.contains('mutton') ||
      s.contains('fish') ||
      s.contains('meat')) {
    return (t, 'nonveg');
  }
  if (s.contains('egg') || s.contains('omlet') || s.contains('omelet')) {
    return (t, 'egg');
  }
  return (t, 'veg');
}

String _encodeDiet(String label, String diet) {
  final clean = label.replaceFirst(RegExp(r'^\[(VEG|EGG|NV)\]\s*'), '').trim();
  return switch (diet) {
    'egg' => '[EGG] $clean',
    'nonveg' => '[NV] $clean',
    _ => clean,
  };
}

Widget _dietDotIcon(String diet) {
  final color = switch (diet) {
    'nonveg' => const Color(0xFFE85A17),
    'egg' => const Color(0xFFEAB308),
    _ => const Color(0xFF22C55E),
  };
  return Container(
    width: 16,
    height: 16,
    decoration: BoxDecoration(
      border: Border.all(color: color, width: 1.5),
      borderRadius: BorderRadius.circular(3),
    ),
    child: Center(
      child: Container(
        width: 7,
        height: 7,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      ),
    ),
  );
}

// ---------------------------------------------------------------------------
// 1. Student Portal (Dark UI matching screenshot: Home & Mess tabs + Bell)
// ---------------------------------------------------------------------------
class StudentPortal extends StatefulWidget {
  const StudentPortal({super.key, required this.netId, required this.hostelId});
  final String netId;
  final String hostelId;

  @override
  State<StudentPortal> createState() => _StudentPortalState();
}

Map<String, dynamic>? activeNoticeForTest(List<dynamic> notices) =>
    _activeNotice(notices);

Map<String, dynamic>? _activeNotice(List<dynamic> notices) {
  if (notices.isEmpty) return null;
  final first = notices.first;
  if (first is! Map<String, dynamic>) return null;
  final expRaw = (first['expires_at'] ?? '').toString().trim();
  if (expRaw.isNotEmpty) {
    final expDt = DateTime.tryParse(expRaw)?.toLocal();
    if (expDt != null && !DateTime.now().isBefore(expDt)) {
      return null;
    }
  }
  final msg = (first['message'] ?? '').toString().trim();
  final img = (first['image_url'] ?? '').toString().trim();
  if (msg.isEmpty && img.isEmpty) return null;
  return first;
}

class _StudentPortalState extends State<StudentPortal>
    with ForegroundSync<StudentPortal> {
  static const _days = [
    'monday',
    'tuesday',
    'wednesday',
    'thursday',
    'friday',
    'saturday',
    'sunday',
  ];
  static const _meals = ['breakfast', 'lunch', 'snacks', 'dinner'];
  static const _timings = {
    'breakfast': '7:30 – 9:30 AM',
    'lunch': '12:15 – 2:15 PM',
    'snacks': '4:30 – 5:30 PM',
    'dinner': '7:30 – 9:30 PM',
  };

  int _tabIndex = 0; // Default to Home tab
  int _dayIndex = DateTime.now().weekday - 1;
  String _selectedMeal = _currentMealByTime();

  Map<String, dynamic>? _menu;
  List<dynamic> _notices = [];
  Map<String, dynamic>? _status;
  Map<String, String> _profile = {};
  bool _loading = true;
  bool _hasNewNotice = false;
  String? _lastSeenNoticeId;
  StreamSubscription<RemoteMessage>? _fcmSub;
  StreamSubscription<RemoteMessage>? _fcmOpenSub;

  @override
  void initState() {
    super.initState();
    _menu = _snapshots.cached('menu');
    _loading = _menu == null;
    _notices = _snapshots.cached('notices')?['notices'] as List? ?? [];
    _lastSeenNoticeId = _snapshots.seenNotice;
    _profile = _demoStudentProfile(widget.netId);
    _loadProfile();
    final initialActive = _activeNotice(_notices);
    _hasNewNotice =
        initialActive != null &&
        initialActive['id']?.toString() != _lastSeenNoticeId;
    watch(_snapshots.counter, (row) {
      final next = validCounter(row, widget.hostelId) ? row : null;
      if (next != _status || _counterFailed != (row != null && next == null)) {
        setState(() {
          _status = next;
          _counterFailed = row != null && next == null;
        });
      }
    });
    repeat(12, _readCounter);
    repeat(45, _readMenu);
    repeat(60, _readNotices);
    _refresh();
    _setupFcm();
  }

  void _handleNotificationEvent(String ev) {
    if (!mounted) return;
    _refresh();
    if (ev == 'notice_updated') {
      _openNoticesPage();
    } else if (ev == 'menu_updated') {
      setState(() => _tabIndex = 1); // Mess tab
    } else if (ev == 'status_updated') {
      _showTokenDialog(); // Token page
    } else {
      setState(() => _tabIndex = 0); // Home tab
    }
  }

  Future<void> _setupFcm() async {
    _onNotificationTap = _handleNotificationEvent;
    try {
      _fcmSub = FirebaseMessaging.onMessage.listen((msg) {
        if (!mounted) return;
        final event = msg.data['event'];
        if (event == 'notice_updated') pushed(_readNotices);
        if (event == 'menu_updated') pushed(_readMenu);
        if (event == 'status_updated' &&
            !_snapshots.acceptEvent(
              msg.data['counter_snapshot'],
              widget.hostelId,
            )) {
          pushed(_readCounter);
        }
        if (msg.notification != null) {
          final nTitle = msg.notification?.title ?? 'Hostel Notice';
          final nBody = msg.notification?.body ?? 'New notice available';
          _localNotifications.show(
            id: DateTime.now().millisecondsSinceEpoch ~/ 1000,
            title: nTitle,
            body: nBody,
            payload: event?.toString() ?? '',
            notificationDetails: NotificationDetails(
              android: AndroidNotificationDetails(
                kNoticesChannel.id,
                kNoticesChannel.name,
                channelDescription: kNoticesChannel.description,
                importance: Importance.max,
                priority: Priority.max,
                playSound: true,
                enableVibration: true,
              ),
            ),
          );
        }
      });
      _fcmOpenSub = FirebaseMessaging.onMessageOpenedApp.listen((msg) {
        final ev = (msg.data['event'] ?? '').toString();
        _handleNotificationEvent(ev);
      });
      final initialMsg = await FirebaseMessaging.instance.getInitialMessage();
      if (initialMsg != null && mounted) {
        final ev = (initialMsg.data['event'] ?? '').toString();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _handleNotificationEvent(ev);
        });
      }
      await FirebaseMessaging.instance.requestPermission();
      if (!mounted) return;
      await FirebaseMessaging.instance.subscribeToTopic(
        'hostel_${widget.hostelId}',
      );
    } catch (_) {
      // Ignore if FCM is unavailable on a simulator/platform without setup
    }
  }

  @override
  void dispose() {
    if (_onNotificationTap == _handleNotificationEvent) {
      _onNotificationTap = null;
    }
    _fcmSub?.cancel();
    _fcmOpenSub?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    await Future.wait([_readMenu(), _readNotices(), _readCounter()]);
  }

  int _today = DateTime.now().weekday;
  Future<void> _readMenu() async {
    final data = await _snapshots.read('menu');
    if (!mounted) return;
    final day = DateTime.now().weekday;
    if (!_loading && _today == day && identical(data, _menu)) return;
    setState(() {
      if (_today != day) {
        _today = day;
        _dayIndex = day - 1;
        _selectedMeal = _currentMealByTime();
      }
      if (data['_status'] == 200) _menu = data;
      _loading = false;
    });
  }

  Future<void> _readNotices() async {
    final data = await _snapshots.read('notices');
    final list = data['notices'];
    if (!mounted || list is! List || identical(list, _notices)) return;
    setState(() {
      _notices = list;
      final active = _activeNotice(list);
      _hasNewNotice =
          active != null && active['id']?.toString() != _lastSeenNoticeId;
    });
  }

  Map<String, String> _demoStudentProfile(String netId) {
    final match = RegExp(r'(\d+)$').firstMatch(netId);
    final n = int.tryParse(match?.group(1) ?? '') ?? 1;
    final idx = (n - 1).clamp(0, 49);
    const firstNames = [
      'Aarav', 'Vivaan', 'Aditya', 'Vihaan', 'Arjun', 'Sai', 'Reyansh',
      'Krishna', 'Ishaan', 'Rohan', 'Diya', 'Ananya', 'Saanvi', 'Aadhya',
      'Kavya', 'Meera', 'Neha', 'Priya', 'Riya', 'Tanvi', 'Kabir', 'Dev',
      'Pranav', 'Karthik', 'Nikhil', 'Siddharth', 'Harsh', 'Yash', 'Varun',
      'Rahul', 'Sneha', 'Pooja', 'Shruti', 'Ishita', 'Aishwarya', 'Nandini',
      'Divya', 'Kriti', 'Aditi', 'Maya', 'Manav', 'Dhruv', 'Aryan', 'Kunal',
      'Ritesh', 'Surya', 'Vikram', 'Akhil', 'Tarun', 'Gaurav',
    ];
    const lastNames = [
      'Sharma', 'Reddy', 'Nair', 'Iyer', 'Patel', 'Verma', 'Rao', 'Gupta',
      'Menon', 'Kumar', 'Singh', 'Joshi', 'Pillai', 'Bhat', 'Mehta', 'Kapoor',
      'Desai', 'Agarwal', 'Kulkarni', 'Jain',
    ];
    const hostels = [
      ('Normal', 'A'),
      ('Premium', 'B'),
      ('Deluxe', 'C'),
      ('Executive', 'D'),
    ];
    final (hostel, block) = hostels[idx % hostels.length];
    final floor = (idx ~/ 10) + 1;
    final room = '$block-$floor${((idx % 10) + 1).toString().padLeft(2, '0')}';
    final laundry = (idx % 3 != 1) ? 'Yes' : 'No';
    return {
      'net_id': netId,
      'name': match != null
          ? '${firstNames[idx]} ${lastNames[idx % lastNames.length]}'
          : netId,
      'email': '$netId@srmist.edu.in',
      'hostel': hostel,
      'room_number': room,
      'laundry': laundry,
    };
  }

  Future<void> _loadProfile() async {
    final prefs = await SharedPreferences.getInstance();
    final key = 'session_profile_${widget.netId}';
    final cachedRaw = prefs.getString(key);
    if (cachedRaw != null) {
      try {
        final m = jsonDecode(cachedRaw);
        if (m is Map && mounted) {
          setState(() {
            _profile = {
              ..._profile,
              for (final e in m.entries)
                if ((e.value?.toString().trim() ?? '').isNotEmpty)
                  e.key.toString(): e.value.toString().trim(),
            };
          });
        }
      } catch (_) {}
    }
    try {
      final res = await _httpJson(
        '$kApiBase/student/profile?net_id=${Uri.encodeQueryComponent(widget.netId)}',
      );
      if (res['_status'] == 200 && res['ok'] == true && mounted) {
        final merged = {
          ..._profile,
          for (final k in const [
            'net_id',
            'name',
            'email',
            'hostel',
            'room_number',
            'laundry',
          ])
            if ((res[k]?.toString().trim() ?? '').isNotEmpty)
              k: res[k].toString().trim(),
        };
        await prefs.setString(key, jsonEncode(merged));
        if (!mounted) return;
        setState(() => _profile = merged);
      }
    } catch (_) {}
  }

  bool _counterFailed = false;
  String get _unknown => _counterFailed ? 'Unavailable' : 'Checking…';
  Future<void> _readCounter() async {
    await _snapshots.read('meal_status');
  }

  String _timeFor(int dayIdx, String meal) {
    final dayName = _days[dayIdx];
    final now = DateTime.now();
    final todayStr =
        '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    final todayIdx = now.weekday - 1;
    final overrides = (_menu?['overrides'] as Map<String, dynamic>?) ?? {};
    final weekly = (_menu?['weekly'] as Map<String, dynamic>?) ?? {};
    String? t;
    if (dayIdx == todayIdx &&
        (overrides[todayStr] as Map<String, dynamic>?)?.containsKey(meal) ==
            true) {
      t = overrides[todayStr][meal]['time']?.toString();
    } else {
      t = weekly[dayName]?[meal]?['time']?.toString();
    }
    if (t != null && t.trim().isNotEmpty) return t.trim();
    return _timings[meal] ?? '';
  }

  List<String> _itemsFor(int dayIdx, String meal) {
    final dayName = _days[dayIdx];
    final now = DateTime.now();
    final todayStr =
        '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    final todayIdx = now.weekday - 1;
    final overrides = (_menu?['overrides'] as Map<String, dynamic>?) ?? {};
    final weekly = (_menu?['weekly'] as Map<String, dynamic>?) ?? {};

    List<dynamic> raw = [];
    if (dayIdx == todayIdx &&
        (overrides[todayStr] as Map<String, dynamic>?)?.containsKey(meal) ==
            true) {
      raw = (overrides[todayStr][meal]['items'] as List<dynamic>?) ?? [];
    } else {
      raw = (weekly[dayName]?[meal]?['items'] as List<dynamic>?) ?? [];
    }
    return raw.map((e) => e.toString()).toList();
  }

  Future<void> _openNoticesPage() async {
    final hadNew = _hasNewNotice;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => NoticesPage(
          notices: _notices,
          hasNewNotice: hadNew,
          onRefresh: () async {
            await _readNotices();
            return _notices;
          },
        ),
      ),
    );
    if (!mounted) return;
    setState(() {
      _hasNewNotice = false;
      final active = _activeNotice(_notices);
      if (active != null) {
        _lastSeenNoticeId = active['id']?.toString();
        if (_lastSeenNoticeId != null) _snapshots.markSeen(_lastSeenNoticeId!);
      }
    });
  }

  Future<void> _showTokenDialog() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) =>
            StudentTokenPage(netId: widget.netId, hostelId: widget.hostelId),
      ),
    );
    if (mounted) _readCounter();
  }

  Widget _buildHomeTab() {
    final isDark = _isDarkTheme(context);
    final bgColor = isDark ? const Color(0xFF161618) : const Color(0xFFF0F2F5);
    final subtleBg = isDark ? const Color(0xFF262629) : const Color(0xFFF3F6FA);
    final borderCol = isDark
        ? const Color(0xFF2E2E32)
        : const Color(0xFFD1D8E2);
    final textPrimary = isDark
        ? const Color(0xFFF5F5F7)
        : const Color(0xFF0F172A);
    final textMuted = isDark
        ? const Color(0xFFB5B5BD)
        : const Color(0xFF475569);
    const brandBlue = Color(0xFF0078D4);
    const openGreen = Color(0xFF22C55E);

    final now = DateTime.now();
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    final todayIdx = now.weekday - 1;
    final todayName =
        _days[todayIdx][0].toUpperCase() + _days[todayIdx].substring(1);
    final dateLine = '$todayName, ${now.day} ${months[now.month - 1]}';

    final counterOpen =
        (_status?['status'] ?? '').toString().toLowerCase() == 'open';
    final nowMins = now.hour * 60 + now.minute;
    const schedule = [
      ('breakfast', 7 * 60 + 30, 9 * 60 + 30),
      ('lunch', 12 * 60 + 15, 14 * 60 + 15),
      ('snacks', 16 * 60 + 30, 17 * 60 + 30),
      ('dinner', 19 * 60 + 30, 21 * 60 + 30),
    ];
    bool messOpen = false;
    String activeMeal = _currentMealByTime();
    for (final (m, start, end) in schedule) {
      if (nowMins >= start && nowMins <= end) {
        messOpen = true;
        activeMeal = m;
        break;
      }
      if (nowMins < start) {
        activeMeal = m;
        break;
      }
    }
    if (!messOpen && nowMins > schedule.last.$3) {
      activeMeal = 'breakfast';
    }
    final mealTitle =
        activeMeal[0].toUpperCase() + activeMeal.substring(1).toLowerCase();
    final activeWindow = _timings[activeMeal] ?? '—';
    final latestNotice = _activeNotice(_notices);
    final noticeImg = (latestNotice?['image_url'] ?? '').toString().trim();
    final noticeTitle = (latestNotice?['title'] ?? '').toString().trim();
    final noticeMsg = (latestNotice?['message'] ?? '').toString().trim();
    final hasNoticeTitle =
        noticeTitle.isNotEmpty && noticeTitle.toLowerCase() != 'notice';
    final chalkBoardBg = isDark
        ? const Color(0xFF202724)
        : const Color(0xFF28332E);
    const chalkText = Color(0xFFF3F0E6);
    const chalkMuted = Color(0xFFD5D2C7);

    return Material(
      color: bgColor,
      child: RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.netId,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: textPrimary,
                          fontSize: 21,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        '$dateLine  ·  ${widget.hostelId.replaceAll('_', ' ')}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: textMuted, fontSize: 12.5),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: subtleBg,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: borderCol),
                  ),
                  child: Text(
                    mealTitle,
                    style: TextStyle(
                      color: textPrimary,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),

            // Compact combined Dining + Token Counter hero (zero wasted space)
            ValueListenableBuilder(
              valueListenable: _snapshots.receipts,
              builder: (context, receipt, child) {
                final statusLabel = _status == null
                    ? _unknown
                    : counterOpen
                    ? _snapshots.openTokenLabel(
                        widget.netId,
                        widget.hostelId,
                        _status!['counter_id'],
                      )
                    : 'Token Closed';
                final isVerified = statusLabel == 'Verified';
                final tokenBadgeText = _status == null
                    ? 'Syncing'
                    : isVerified
                    ? 'Verified'
                    : counterOpen
                    ? 'Token Open'
                    : 'Token Closed';
                final diningAccent = messOpen ? openGreen : textMuted;
                final stateKey = isVerified
                    ? 'home_verified'
                    : messOpen
                    ? 'home_open'
                    : 'home_closed';
                final assetPath =
                    'assets/${stateKey}_${isDark ? 'dark' : 'light'}.png';
                final headline = isVerified
                    ? 'Meal Verified'
                    : messOpen
                    ? '$mealTitle is Open'
                    : 'Mess Closed';
                final subLine = _status == null
                    ? 'Checking QR scanner status…'
                    : isVerified
                    ? 'Your $mealTitle token is verified for this session.'
                    : counterOpen
                    ? 'QR scanner is live — tap to generate token.'
                    : messOpen
                    ? 'Dining hall is open · QR scanner is off.'
                    : 'Next meal: $mealTitle ($activeWindow).';

                return Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 7.5,
                            height: 7.5,
                            decoration: BoxDecoration(
                              color: diningAccent,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 7),
                          Text(
                            messOpen ? 'MESS OPEN' : 'MESS CLOSED',
                            style: TextStyle(
                              color: diningAccent,
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.9,
                            ),
                          ),
                          const Spacer(),
                          Text(
                            activeWindow,
                            style: TextStyle(
                              color: textMuted,
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      // Single compact illustration centered with QR scanner at bottom-right corner
                      GestureDetector(
                        onTap: _showTokenDialog,
                        child: SizedBox(
                          width: double.infinity,
                          height: 106,
                          child: Stack(
                            clipBehavior: Clip.none,
                            children: [
                              Center(
                                child: Image.asset(
                                  assetPath,
                                  width: 184,
                                  height: 102,
                                  fit: BoxFit.contain,
                                ),
                              ),
                              Positioned(
                                right: -2,
                                bottom: -18,
                                child: Tooltip(
                                  message: tokenBadgeText,
                                  child: Opacity(
                                    opacity: isDark ? 0.32 : 0.28,
                                    child: CustomPaint(
                                      size: const Size(78, 78),
                                      painter: _QrScannerStatusPainter(
                                        color: _status == null
                                            ? textMuted
                                            : isVerified
                                            ? (isDark
                                                  ? const Color(0xFF7CB2E8)
                                                  : const Color(0xFF3E78AD))
                                            : counterOpen
                                            ? (isDark
                                                  ? const Color(0xFF6EC289)
                                                  : const Color(0xFF3D8A5A))
                                            : (isDark
                                                  ? const Color(0xFFE07A7A)
                                                  : const Color(0xFFB55353)),
                                        isOpen: counterOpen && !isVerified,
                                        isVerified: isVerified,
                                        isSyncing: _status == null,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        headline,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: textPrimary,
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subLine,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: textMuted,
                          fontSize: 12.5,
                          height: 1.3,
                        ),
                      ),
                      const SizedBox(height: 10),
                      SizedBox(
                        width: double.infinity,
                        height: 42,
                        child: ElevatedButton.icon(
                          onPressed: _showTokenDialog,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: brandBlue,
                            foregroundColor: Colors.white,
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          icon: Icon(
                            isVerified ? Icons.verified_outlined : Icons.qr_code_2,
                            size: 19,
                          ),
                          label: Text(
                            isVerified ? 'View Stamp' : 'Open Token',
                            style: const TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
            const SizedBox(height: 16),

            // Open, unboxed hand-illustrated Notice Board (chalk text + zoomable image)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  InkWell(
                    onTap: _openNoticesPage,
                    borderRadius: BorderRadius.circular(8),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Row(
                        children: [
                          Text(
                            'Notice Board',
                            style: TextStyle(
                              color: textPrimary,
                              fontSize: 15.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          if (_hasNewNotice) ...[
                            const SizedBox(width: 8),
                            Container(
                              width: 8,
                              height: 8,
                              decoration: const BoxDecoration(
                                color: brandBlue,
                                shape: BoxShape.circle,
                              ),
                            ),
                          ],
                          const Spacer(),
                          const Text(
                            'Open',
                            style: TextStyle(
                              color: brandBlue,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(width: 2),
                          const Icon(
                            Icons.chevron_right,
                            size: 18,
                            color: brandBlue,
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      if (latestNotice == null) {
                        const emptyRatio = 679.0 / 436.0;
                        final w = constraints.maxWidth.clamp(0.0, 360.0);
                        final h = w / emptyRatio;
                        return Center(
                          child: GestureDetector(
                            onTap: _openNoticesPage,
                            child: SizedBox(
                              width: w,
                              height: h,
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  Positioned(
                                    left: w * 0.06,
                                    top: h * 0.15,
                                    right: w * 0.06,
                                    bottom: h * 0.08,
                                    child: Center(
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 22,
                                        ),
                                        child: Text(
                                          'No active notice right now.',
                                          textAlign: TextAlign.center,
                                          style: GoogleFonts.patrickHand(
                                            color: textMuted,
                                            fontSize: 19,
                                            letterSpacing: 0.3,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                  IgnorePointer(
                                    child: Image.asset(
                                      'assets/notice_empty_${isDark ? 'dark' : 'light'}.png',
                                      fit: BoxFit.fill,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      }

                      const frameRatio = 584.0 / 405.0;
                      final w = constraints.maxWidth.clamp(0.0, 376.0);
                      final h = w / frameRatio;
                      final innerTop = h * 0.214;
                      final innerBottom = h * 0.065;
                      final innerHeight = h - innerTop - innerBottom;
                      final hasText = hasNoticeTitle || noticeMsg.isNotEmpty;

                      return Center(
                        child: SizedBox(
                          width: w,
                          height: h,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              Positioned(
                                left: w * 0.048,
                                top: innerTop,
                                right: w * 0.046,
                                bottom: innerBottom,
                                child: ColoredBox(
                                  color: chalkBoardBg,
                                  child: noticeImg.isNotEmpty && hasText
                                      ? Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.stretch,
                                          children: [
                                            GestureDetector(
                                              onTap: _openNoticesPage,
                                              child: Padding(
                                                padding:
                                                    const EdgeInsets.fromLTRB(
                                                      24,
                                                      8,
                                                      24,
                                                      4,
                                                    ),
                                                child: Column(
                                                  mainAxisSize:
                                                      MainAxisSize.min,
                                                  children: [
                                                    if (hasNoticeTitle)
                                                      Text(
                                                        noticeTitle,
                                                        maxLines: 1,
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                        textAlign:
                                                            TextAlign.center,
                                                        style:
                                                            GoogleFonts.patrickHand(
                                                              color: chalkText,
                                                              fontSize: 16.5,
                                                              fontWeight:
                                                                  FontWeight
                                                                      .w600,
                                                              letterSpacing:
                                                                  0.3,
                                                            ),
                                                      ),
                                                    if (noticeMsg.isNotEmpty)
                                                      Text(
                                                        noticeMsg,
                                                        maxLines: 2,
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                        textAlign:
                                                            TextAlign.center,
                                                        style:
                                                            GoogleFonts.patrickHand(
                                                              color: chalkMuted,
                                                              fontSize: 14.5,
                                                              height: 1.15,
                                                              letterSpacing:
                                                                  0.2,
                                                            ),
                                                      ),
                                                  ],
                                                ),
                                              ),
                                            ),
                                            Expanded(
                                              child: GestureDetector(
                                                onTap: () =>
                                                    _openZoomedNoticeImage(
                                                      context,
                                                      noticeImg,
                                                    ),
                                                child: Padding(
                                                  padding:
                                                      const EdgeInsets.fromLTRB(
                                                        6,
                                                        2,
                                                        6,
                                                        6,
                                                      ),
                                                  child:
                                                      _AutoLandscapeNoticeImage(
                                                        url: noticeImg,
                                                        height:
                                                            innerHeight * 0.65,
                                                        backgroundColor:
                                                            chalkBoardBg,
                                                      ),
                                                ),
                                              ),
                                            ),
                                          ],
                                        )
                                      : noticeImg.isNotEmpty
                                      ? GestureDetector(
                                          onTap: () => _openZoomedNoticeImage(
                                            context,
                                            noticeImg,
                                          ),
                                          child: _AutoLandscapeNoticeImage(
                                            url: noticeImg,
                                            height: innerHeight,
                                            backgroundColor: chalkBoardBg,
                                          ),
                                        )
                                      : GestureDetector(
                                          onTap: _openNoticesPage,
                                          child: Center(
                                            child: Padding(
                                              padding:
                                                  const EdgeInsets.fromLTRB(
                                                    26,
                                                    14,
                                                    26,
                                                    12,
                                                  ),
                                              child: Column(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  if (hasNoticeTitle) ...[
                                                    Text(
                                                      noticeTitle,
                                                      maxLines: 2,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      textAlign:
                                                          TextAlign.center,
                                                      style:
                                                          GoogleFonts.patrickHand(
                                                            color: chalkText,
                                                            fontSize: 21,
                                                            fontWeight:
                                                                FontWeight.w600,
                                                            letterSpacing: 0.4,
                                                          ),
                                                    ),
                                                    if (noticeMsg.isNotEmpty)
                                                      const SizedBox(height: 6),
                                                  ],
                                                  if (noticeMsg.isNotEmpty)
                                                    Text(
                                                      noticeMsg,
                                                      maxLines: 5,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      textAlign:
                                                          TextAlign.center,
                                                      style:
                                                          GoogleFonts.patrickHand(
                                                            color: chalkMuted,
                                                            fontSize: 17.5,
                                                            height: 1.28,
                                                            letterSpacing: 0.25,
                                                          ),
                                                    ),
                                                ],
                                              ),
                                            ),
                                          ),
                                        ),
                                ),
                              ),
                              IgnorePointer(
                                child: Image.asset(
                                  'assets/notice_board_${isDark ? 'dark' : 'light'}.png',
                                  fit: BoxFit.fill,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  bool _isMealServingNow(int dayIdx, String meal) =>
      dayIdx == DateTime.now().weekday - 1 &&
      _status?['status'] == 'open' &&
      _status?['meal'] == meal;

  Widget _buildMessTab() {
    final isDark = _isDarkTheme(context);
    final bgColor = isDark ? const Color(0xFF161618) : const Color(0xFFF0F2F5);
    final pillBg = isDark ? const Color(0xFF242428) : const Color(0xFFE6EAF0);
    final borderCol = isDark
        ? const Color(0xFF2E2E32)
        : const Color(0xFFD1D8E2);
    final textPrimary = isDark
        ? const Color(0xFFF5F5F7)
        : const Color(0xFF0F172A);
    final textMuted = isDark
        ? const Color(0xFFB5B5BD)
        : const Color(0xFF475569);
    const brandBlue = Color(0xFF0078D4);
    const openGreen = Color(0xFF22C55E);
    const closedRed = Color(0xFFEF4444);

    final dayLabel =
        _days[_dayIndex][0].toUpperCase() + _days[_dayIndex].substring(1);
    final mealTitle =
        _selectedMeal[0].toUpperCase() + _selectedMeal.substring(1);
    final mealAsset =
        'assets/meal_${_selectedMeal}_${isDark ? 'dark' : 'light'}.png';
    final open = (_status?['status'] ?? '').toString().toLowerCase() == 'open';

    final tokenButton = Material(
      color: brandBlue,
      elevation: 4,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        onTap: _showTokenDialog,
        borderRadius: BorderRadius.circular(20),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.qr_code_2, color: Colors.white, size: 28),
              const SizedBox(width: 10),
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Token',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      height: 1.1,
                    ),
                  ),
                  const SizedBox(height: 2),
                  ValueListenableBuilder(
                    valueListenable: _snapshots.receipts,
                    builder: (context, receipt, child) => Text(
                      _status == null
                          ? _unknown
                          : open
                          ? _snapshots.openTokenLabel(
                              widget.netId,
                              widget.hostelId,
                              _status!['counter_id'],
                            )
                          : 'Closed',
                      style: TextStyle(
                        color: _status == null
                            ? Colors.white
                            : open
                            ? const Color(0xFF4ADE80)
                            : const Color(0xFFFF6B6B),
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        height: 1.1,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );

    if (_menu == null) {
      return Material(
        color: bgColor,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Center(
              child: _loading
                  ? const CircularProgressIndicator()
                  : const Text('Menu unavailable. Retrying automatically…'),
            ),
            Positioned(right: 16, bottom: 16, child: tokenButton),
          ],
        ),
      );
    }

    final items = _itemsFor(_dayIndex, _selectedMeal);
    final servingNow = _isMealServingNow(_dayIndex, _selectedMeal);
    final statusColor = _status == null
        ? textMuted
        : servingNow
        ? openGreen
        : closedRed;

    return Material(
      color: bgColor,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Column(
            children: [
              // Clean day switcher (minimal borderless bar with subtle pill)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
                child: Row(
                  children: [
                    IconButton(
                      icon: Icon(Icons.chevron_left, color: textPrimary),
                      onPressed: () =>
                          setState(() => _dayIndex = (_dayIndex + 6) % 7),
                    ),
                    Expanded(
                      child: Center(
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.calendar_today_outlined,
                              color: textMuted,
                              size: 15,
                            ),
                            const SizedBox(width: 7),
                            Text(
                              dayLabel,
                              style: TextStyle(
                                color: textPrimary,
                                fontSize: 17,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    IconButton(
                      icon: Icon(Icons.chevron_right, color: textPrimary),
                      onPressed: () =>
                          setState(() => _dayIndex = (_dayIndex + 1) % 7),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                child: LiquidTabs(
                  tabs: _meals
                      .map((m) => m[0].toUpperCase() + m.substring(1))
                      .toList(),
                  selectedIndex: _meals.indexOf(_selectedMeal).clamp(0, 3),
                  onSelected: (i) => setState(() => _selectedMeal = _meals[i]),
                  trackColor: pillBg,
                  borderColor: borderCol,
                  indicatorColor: brandBlue,
                  inactiveTextColor: textMuted,
                  activeTextColor: Colors.white,
                ),
              ),
              // Zero extra vertical space for art: subtle meal linework blends behind the menu
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Row(
                  children: [
                    Text(
                      _timeFor(_dayIndex, _selectedMeal),
                      style: TextStyle(
                        color: textMuted,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const Spacer(),
                    Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        color: statusColor,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      _status == null
                          ? _unknown
                          : servingNow
                          ? 'Serving Now'
                          : 'Closed',
                      style: TextStyle(
                        color: statusColor,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
              Divider(color: borderCol, height: 1),
              // Unboxed menu items with blended non-negative linework watermark behind
              Expanded(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    IgnorePointer(
                      child: Align(
                        alignment: const Alignment(0.55, -0.1),
                        child: Opacity(
                          opacity: isDark ? 0.16 : 0.14,
                          child: Image.asset(
                            mealAsset,
                            width: 265,
                            fit: BoxFit.contain,
                          ),
                        ),
                      ),
                    ),
                    items.isEmpty
                        ? Center(
                            child: Text(
                              'No items listed for $mealTitle.',
                              style: TextStyle(
                                color: textMuted,
                                fontSize: 14.5,
                              ),
                            ),
                          )
                        : ListView.separated(
                            padding: const EdgeInsets.fromLTRB(0, 4, 0, 100),
                            itemCount: items.length,
                            separatorBuilder: (_, _) => Divider(
                              color: borderCol,
                              height: 1,
                              indent: 48,
                              endIndent: 16,
                            ),
                            itemBuilder: (_, i) {
                              final item = items[i];
                              final (label, diet) = _parseDiet(item);
                              return Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 20,
                                  vertical: 15,
                                ),
                                child: Row(
                                  children: [
                                    _dietDotIcon(diet),
                                    const SizedBox(width: 14),
                                    Expanded(
                                      child: Text(
                                        label,
                                        style: TextStyle(
                                          color: textPrimary,
                                          fontSize: 16,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                  ],
                ),
              ),
            ],
          ),
          // Fixed Token button (no Scaffold FAB intro/scale/rotation animation)
          Positioned(right: 16, bottom: 16, child: tokenButton),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = _isDarkTheme(context);
    final bgColor = isDark ? const Color(0xFF161618) : const Color(0xFFF0F2F5);
    final barColor = isDark ? const Color(0xFF1A1A1C) : const Color(0xFFE9EEF5);
    final fgColor = isDark ? const Color(0xFFF5F5F7) : const Color(0xFF0F172A);
    final divColor = isDark ? const Color(0xFF2E2E32) : const Color(0xFFD1D8E2);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Color(0xFF0078D4),
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
        systemNavigationBarColor: Color(0xFF0078D4),
        systemNavigationBarIconBrightness: Brightness.light,
      ),
      child: Scaffold(
        backgroundColor: bgColor,
        appBar: AppBar(
          backgroundColor: barColor,
          foregroundColor: fgColor,
          elevation: 0,
          systemOverlayStyle: const SystemUiOverlayStyle(
            statusBarColor: Color(0xFF0078D4),
            statusBarIconBrightness: Brightness.light,
            statusBarBrightness: Brightness.dark,
            systemNavigationBarColor: Color(0xFF0078D4),
            systemNavigationBarIconBrightness: Brightness.light,
          ),
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(1),
            child: Divider(height: 1, thickness: 1, color: divColor),
          ),
          title: Text(
            _tabIndex == 0 ? 'Home' : (_tabIndex == 1 ? 'Mess' : 'Profile'),
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
          ),
          actions: [
            Stack(
              children: [
                IconButton(
                  onPressed: _openNoticesPage,
                  icon: Icon(Icons.notifications_none, color: fgColor),
                ),
                if (_hasNewNotice)
                  Positioned(
                    right: 10,
                    top: 10,
                    child: Container(
                      width: 8,
                      height: 8,
                      decoration: const BoxDecoration(
                        color: Color(0xFF0078D4),
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
              ],
            ),
            Builder(
              builder: (btnCtx) => IconButton(
                onPressed: () {
                  final box = btnCtx.findRenderObject() as RenderBox?;
                  final origin = box != null
                      ? box.localToGlobal(box.size.center(Offset.zero))
                      : Offset(MediaQuery.of(context).size.width - 72, 48);
                  toggleThemeWithReveal(context, origin);
                },
                tooltip: 'Toggle Light / Dark theme',
                icon: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 260),
                  transitionBuilder: (child, anim) => RotationTransition(
                    turns: anim,
                    child: ScaleTransition(scale: anim, child: child),
                  ),
                  child: Icon(
                    isDark
                        ? Icons.light_mode_outlined
                        : Icons.dark_mode_outlined,
                    key: ValueKey(isDark),
                    color: fgColor,
                  ),
                ),
              ),
            ),
            IconButton(
              onPressed: _refresh,
              icon: Icon(Icons.refresh, color: fgColor),
            ),
          ],
        ),
        body: IndexedStack(
          index: _tabIndex,
          children: [_buildHomeTab(), _buildMessTab(), _buildProfileTab()],
        ),
        bottomNavigationBar: Container(
          decoration: BoxDecoration(
            color: barColor,
            border: Border(top: BorderSide(color: divColor, width: 1)),
          ),
          child: SafeArea(
            child: _LiquidBottomNavBar(
              selectedIndex: _tabIndex,
              onSelected: (i) => setState(() => _tabIndex = i),
              isDark: isDark,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildProfileTab() {
    final isDark = _isDarkTheme(context);
    final bgColor = isDark ? const Color(0xFF161618) : const Color(0xFFF0F2F5);
    final cardSurface = isDark ? const Color(0xFF1F1F23) : Colors.white;
    final photoBg = isDark ? const Color(0xFF28282D) : const Color(0xFFF1F5F9);
    final borderCol = isDark
        ? const Color(0xFF2E2E32)
        : const Color(0xFFD1D8E2);
    final textPrimary = isDark
        ? const Color(0xFFF5F5F7)
        : const Color(0xFF0F172A);
    final textMuted = isDark
        ? const Color(0xFFB5B5BD)
        : const Color(0xFF475569);
    const brandBlue = Color(0xFF0078D4);
    const openGreen = Color(0xFF22C55E);
    const closedRed = Color(0xFFEF4444);

    final counterOpen =
        (_status?['status'] ?? '').toString().toLowerCase() == 'open';
    final name = _profile['name']?.isNotEmpty == true
        ? _profile['name']!
        : widget.netId;
    final email = _profile['email']?.isNotEmpty == true
        ? _profile['email']!
        : '${widget.netId}@srmist.edu.in';
    final hostelLabel = _profile['hostel']?.isNotEmpty == true
        ? _profile['hostel']!
        : widget.hostelId.replaceAll('_', ' ');
    final roomNumber = _profile['room_number']?.isNotEmpty == true
        ? _profile['room_number']!
        : '—';
    final laundry = _profile['laundry']?.isNotEmpty == true
        ? _profile['laundry']!
        : 'No';
    final laundryYes = laundry.toLowerCase() == 'yes';
    final idAsset = 'assets/id_card_${isDark ? 'dark' : 'light'}.png';
    final initial = name.trim().isNotEmpty ? name.trim()[0].toUpperCase() : 'S';
    final idCode = widget.netId
        .toUpperCase()
        .replaceAll(RegExp(r'[^A-Z0-9]'), '');

    return Material(
      color: bgColor,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(0, 0, 0, 24),
        children: [
          // Compact Hanging Student ID Card (no wasted top space)
          LayoutBuilder(
            builder: (context, constraints) {
              const wMax = 382.0;
              final w = (constraints.maxWidth - 20).clamp(290.0, wMax);
              // Trimmed image: 585x486 -> top=0.2305, slotB=0.2984, bottom=0.0350
              final h = w * 0.96;
              final left = w * 0.029;
              final right = w * 0.029;
              final top = h * 0.2305;
              final bottom = h * 0.035;
              final slotBottomRel = h * (0.2984 - 0.2305) + 4;

              return Center(
                child: SizedBox(
                  width: w,
                  height: h,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Positioned(
                        left: left,
                        top: top,
                        right: right,
                        bottom: bottom,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(13),
                          child: ColoredBox(
                            color: cardSurface,
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(
                                16,
                                7,
                                16,
                                10,
                              ),
                              child: ValueListenableBuilder(
                                valueListenable: _snapshots.receipts,
                                builder: (context, receipt, child) {
                                  final label = _status == null
                                      ? _unknown
                                      : counterOpen
                                      ? _snapshots.openTokenLabel(
                                          widget.netId,
                                          widget.hostelId,
                                          _status!['counter_id'],
                                        )
                                      : 'Closed';
                                  final isVerified = label == 'Verified';
                                  final dot = _status == null
                                      ? textMuted
                                      : isVerified
                                      ? brandBlue
                                      : counterOpen
                                      ? openGreen
                                      : closedRed;

                                  return Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      SizedBox(
                                        height: slotBottomRel,
                                        child: Row(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.center,
                                          children: [
                                            Image.asset(
                                              'assets/h360_wordmark_blue.png',
                                              height: 22,
                                              fit: BoxFit.contain,
                                            ),
                                            const Spacer(),
                                            Container(
                                              width: 6.5,
                                              height: 6.5,
                                              decoration: BoxDecoration(
                                                color: dot,
                                                shape: BoxShape.circle,
                                              ),
                                            ),
                                            const SizedBox(width: 5),
                                            Text(
                                              label,
                                              style: TextStyle(
                                                color: dot,
                                                fontSize: 11,
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      Divider(
                                        height: 10,
                                        thickness: 1,
                                        color: borderCol,
                                      ),
                                      // Primary Student Identity Row
                                      Expanded(
                                        child: Column(
                                          mainAxisAlignment:
                                              MainAxisAlignment.center,
                                          children: [
                                            Row(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.center,
                                              children: [
                                                Container(
                                                  width: 60,
                                                  height: 74,
                                                  decoration: BoxDecoration(
                                                    color: photoBg,
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                          8,
                                                        ),
                                                    border: Border.all(
                                                      color: borderCol,
                                                    ),
                                                  ),
                                                  child: Column(
                                                    children: [
                                                      Expanded(
                                                        child: Center(
                                                          child: Text(
                                                            initial,
                                                            style: TextStyle(
                                                              color:
                                                                  textPrimary,
                                                              fontSize: 28,
                                                              fontWeight:
                                                                  FontWeight
                                                                      .w700,
                                                            ),
                                                          ),
                                                        ),
                                                      ),
                                                      Container(
                                                        width: double.infinity,
                                                        padding:
                                                            const EdgeInsets.symmetric(
                                                              vertical: 2.5,
                                                            ),
                                                        decoration: const BoxDecoration(
                                                          color: brandBlue,
                                                          borderRadius:
                                                              BorderRadius.vertical(
                                                                bottom:
                                                                    Radius.circular(
                                                                      7,
                                                                    ),
                                                              ),
                                                        ),
                                                        child: const Text(
                                                          'STUDENT',
                                                          textAlign:
                                                              TextAlign.center,
                                                          style: TextStyle(
                                                            color: Colors.white,
                                                            fontSize: 7,
                                                            fontWeight:
                                                                FontWeight.w800,
                                                            letterSpacing: 0.8,
                                                          ),
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                                const SizedBox(width: 13),
                                                Expanded(
                                                  child: Column(
                                                    crossAxisAlignment:
                                                        CrossAxisAlignment
                                                            .start,
                                                    mainAxisSize:
                                                        MainAxisSize.min,
                                                    children: [
                                                      Text(
                                                        name,
                                                        maxLines: 1,
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                        style: TextStyle(
                                                          color: textPrimary,
                                                          fontSize: 18,
                                                          fontWeight:
                                                              FontWeight.w800,
                                                          height: 1.15,
                                                        ),
                                                      ),
                                                      const SizedBox(height: 3),
                                                      Text(
                                                        'NET ID · ${widget.netId}',
                                                        maxLines: 1,
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                        style: TextStyle(
                                                          color: brandBlue,
                                                          fontSize: 11.5,
                                                          fontWeight:
                                                              FontWeight.w700,
                                                          letterSpacing: 0.4,
                                                        ),
                                                      ),
                                                      const SizedBox(height: 3),
                                                      Text(
                                                        email,
                                                        maxLines: 1,
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                        style: TextStyle(
                                                          color: textMuted,
                                                          fontSize: 11.5,
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                              ],
                                            ),
                                            const SizedBox(height: 12),
                                            Divider(
                                              height: 1,
                                              thickness: 1,
                                              color: borderCol,
                                            ),
                                            const SizedBox(height: 10),
                                            Row(
                                              children: [
                                                Expanded(
                                                  child: Column(
                                                    crossAxisAlignment:
                                                        CrossAxisAlignment
                                                            .start,
                                                    children: [
                                                      Text(
                                                        'HOSTEL',
                                                        style: TextStyle(
                                                          color: textMuted,
                                                          fontSize: 8.5,
                                                          fontWeight:
                                                              FontWeight.w700,
                                                          letterSpacing: 0.8,
                                                        ),
                                                      ),
                                                      const SizedBox(height: 2),
                                                      Text(
                                                        hostelLabel,
                                                        maxLines: 1,
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                        style: TextStyle(
                                                          color: textPrimary,
                                                          fontSize: 13.5,
                                                          fontWeight:
                                                              FontWeight.w700,
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                                Expanded(
                                                  child: Column(
                                                    crossAxisAlignment:
                                                        CrossAxisAlignment
                                                            .center,
                                                    children: [
                                                      Text(
                                                        'ROOM NO.',
                                                        style: TextStyle(
                                                          color: textMuted,
                                                          fontSize: 8.5,
                                                          fontWeight:
                                                              FontWeight.w700,
                                                          letterSpacing: 0.8,
                                                        ),
                                                      ),
                                                      const SizedBox(height: 2),
                                                      Text(
                                                        roomNumber,
                                                        maxLines: 1,
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                        style: TextStyle(
                                                          color: textPrimary,
                                                          fontSize: 13.5,
                                                          fontWeight:
                                                              FontWeight.w700,
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                                Expanded(
                                                  child: Column(
                                                    crossAxisAlignment:
                                                        CrossAxisAlignment.end,
                                                    children: [
                                                      Text(
                                                        'LAUNDRY',
                                                        style: TextStyle(
                                                          color: textMuted,
                                                          fontSize: 8.5,
                                                          fontWeight:
                                                              FontWeight.w700,
                                                          letterSpacing: 0.8,
                                                        ),
                                                      ),
                                                      const SizedBox(height: 2),
                                                      Text(
                                                        laundryYes
                                                            ? 'Yes'
                                                            : 'No',
                                                        style: TextStyle(
                                                          color: laundryYes
                                                              ? openGreen
                                                              : textMuted,
                                                          fontSize: 13.5,
                                                          fontWeight:
                                                              FontWeight.w700,
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ],
                                        ),
                                      ),
                                      Divider(
                                        height: 10,
                                        thickness: 1,
                                        color: borderCol,
                                      ),
                                      Row(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.center,
                                        children: [
                                          Expanded(
                                            child: Text(
                                              'ID · ${idCode.isEmpty ? 'STUDENT' : idCode}',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                color: textMuted,
                                                fontSize: 10,
                                                fontWeight: FontWeight.w600,
                                                letterSpacing: 1.0,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          SizedBox(
                                            width: 100,
                                            height: 18,
                                            child: CustomPaint(
                                              painter: _IdBarcodePainter(
                                                seed: idCode.isEmpty
                                                    ? 'H360'
                                                    : idCode,
                                                color: textPrimary,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  );
                                },
                              ),
                            ),
                          ),
                        ),
                      ),
                      IgnorePointer(
                        child: Image.asset(idAsset, fit: BoxFit.fill),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 24),

          // Only Theme and Sign Out kept on Profile page (clean hairline rows)
          Divider(height: 1, color: borderCol),
          Builder(
            builder: (btnCtx) => ListTile(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 20,
                vertical: 4,
              ),
              leading: Icon(
                isDark ? Icons.dark_mode_outlined : Icons.light_mode_outlined,
                color: textPrimary,
              ),
              title: Text(
                'Theme',
                style: TextStyle(
                  color: textPrimary,
                  fontSize: 15.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              subtitle: Text(
                isDark ? 'Dark' : 'Light',
                style: TextStyle(color: textMuted, fontSize: 13),
              ),
              trailing: Icon(Icons.chevron_right, color: textMuted),
              onTap: () {
                final box = btnCtx.findRenderObject() as RenderBox?;
                final origin = box != null
                    ? box.localToGlobal(box.size.center(Offset.zero))
                    : Offset(MediaQuery.of(context).size.width / 2, 200);
                toggleThemeWithReveal(context, origin);
              },
            ),
          ),
          Divider(height: 1, indent: 60, endIndent: 16, color: borderCol),
          ListTile(
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 20,
              vertical: 4,
            ),
            leading: const Icon(Icons.logout, color: closedRed),
            title: const Text(
              'Sign Out',
              style: TextStyle(
                color: closedRed,
                fontSize: 15.5,
                fontWeight: FontWeight.w600,
              ),
            ),
            onTap: () => _logout(context),
          ),
          Divider(height: 1, color: borderCol),
        ],
      ),
    );
  }
}

class StudentTokenPage extends StatefulWidget {
  const StudentTokenPage({
    super.key,
    required this.netId,
    required this.hostelId,
    this.readStatus,
    this.readToken,
    this.store,
    this.readScan,
    this.signToken,
  });

  final String netId;
  final String hostelId;
  final Future<Json> Function()? readStatus;
  final Future<Json> Function()? readToken;
  final SnapshotStore? store;
  final Future<Json> Function(String)? readScan;
  final Future<Json> Function(String)? signToken;

  @override
  State<StudentTokenPage> createState() => _StudentTokenPageState();
}

class _StudentTokenPageState extends State<StudentTokenPage>
    with ForegroundSync<StudentTokenPage> {
  Json? _status;
  String? _qrData;
  int? _slot;
  int _secondsLeft = 30;
  final Map<int, String> _signedSlots = {};
  int _clockOffsetSec = 0;
  bool _fetchingSlots = false;
  bool _isVerified = false;
  String _verifiedMeal = '';
  int _scannedEpoch = 0;
  StreamSubscription<RemoteMessage>? _scanFcmSub;
  Timer? _clock;
  int _session = 0;
  int _readNumber = 0;
  int _scanNumber = 0;
  bool _generating = false;
  bool _initialScan = false;
  bool get _verifying => _generating || _initialScan;
  bool _offline = false;
  bool _scanFailed = false;
  late final AppLifecycleListener _lifecycle;
  String get _cid => _status?['counter_id']?.toString() ?? '';

  SnapshotStore get _store => widget.store ?? _snapshots;
  bool _hidden = false;
  bool _resolving = false;
  bool _restored = false;
  bool get _combined => widget.readStatus == null;
  static const _screenSecurity = MethodChannel('hostel/screen_security');

  static Future<void> _setScreenSecure(bool secure) async {
    try {
      await _screenSecurity.invokeMethod<void>('setSecure', {'secure': secure});
    } catch (_) {
      // Ignore on unsupported platforms (e.g., web, tests).
    }
  }

  @override
  void initState() {
    super.initState();
    _setScreenSecure(true);
    _lifecycle = AppLifecycleListener(
      onHide: () {
        _hidden = true;
        _resolving = false;
        _readNumber++;
        _acceptStatus(null);
      },
      onResume: () {
        _hidden = false;
        if (_combined) _resolveToken();
      },
    );
    if (_combined) {
      watch(_store.counter, (row) {
        if (_hidden) return;
        // A newer session invalidates a restored receipt even during revalidation.
        if (!_resolving ||
            (_isVerified &&
                validCounter(row, widget.hostelId) &&
                (row?['counter_id'] != _cid || row?['status'] != 'open'))) {
          _acceptStatus(row);
        }
      }, initial: false);
      _resolveToken();
    } else {
      _refreshStatus();
    }
    repeat(5, _refreshStatus);
    repeat(10, () {
      if (_qrData != null || _scanFailed) _checkScan();
    });
    _setupScanListener();
    _clock = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_isVerified) {
        setState(() {});
      } else if (_qrData != null) {
        _updateSlot();
      }
    });
  }

  Future<void> _setupScanListener() async {
    try {
      _scanFcmSub = FirebaseMessaging.onMessage.listen((msg) {
        final event = msg.data['event'].toString();
        // The student portal publishes counter events to the shared store.
        // Legacy pushes contain no session ID. Confirm against this counter.
        if (event.startsWith('user_scanned:')) pushed(_checkScan);
      });
      await FirebaseMessaging.instance.subscribeToTopic(
        'hostel_user_${widget.netId}',
      );
    } catch (_) {
      // Foreground checks also work without messaging.
    }
  }

  @override
  void dispose() {
    _setScreenSecure(false);
    _lifecycle.dispose();
    _scanFcmSub?.cancel();
    _clock?.cancel();
    super.dispose();
  }

  String _formatElapsed() {
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final elapsed = (nowSec - _scannedEpoch).clamp(0, 999999);
    final mins = (elapsed ~/ 60).toString().padLeft(2, '0');
    final secs = (elapsed % 60).toString().padLeft(2, '0');
    return '$mins:$secs';
  }

  Future<void> _resolveToken() async {
    if (_hidden || _resolving) return;
    final number = ++_readNumber;
    _resolving = true;
    final saved = _store.receipt;
    final current = _store.counter.value;
    if (saved != null &&
        saved.user == widget.netId &&
        saved.hostel == widget.hostelId &&
        current?['status'] == 'open' &&
        saved.counterId == current?['counter_id']) {
      _restored = true;
      _acceptStatus(current, decision: saved.scan);
    }
    final result =
        await (widget.readToken?.call() ??
            _httpJson(
              '$kApiBase/student/token-state?hostel_id=${Uri.encodeQueryComponent(widget.hostelId)}&user_id=${Uri.encodeQueryComponent(widget.netId)}',
            ));
    if (!mounted || number != _readNumber) return;
    final raw = result['counter'];
    if (result['_status'] == 200 &&
        raw is Json &&
        raw['hostel_id'] == widget.hostelId &&
        result['scanned'] is bool &&
        result['counter_open'] == (raw['status'] == 'open') &&
        validCounter({...raw, '_status': 200}, widget.hostelId) &&
        DateTime.tryParse('${raw['updated_at']}') != null) {
      _store.acceptEvent(raw, widget.hostelId);
      _resolving = false;
      final latest = _store.cached('meal_status');
      final matches =
          latest?['counter_id'] == raw['counter_id'] &&
          latest?['status'] == raw['status'];
      _acceptStatus(latest, decision: matches ? result : null);
    } else {
      _resolving = false;
      final latest = _store.cached('meal_status');
      if (_isVerified &&
          latest?['status'] == 'open' &&
          latest?['counter_id'] == _cid) {
        setState(() => _offline = true);
        return;
      }
      _acceptStatus({'_status': 0});
    }
  }

  Future<void> _refreshStatus() async {
    if (_hidden || _resolving) return;
    if (_combined && (_status == null || _offline)) return _resolveToken();
    final number = ++_readNumber;
    final response =
        await (widget.readStatus?.call() ?? _store.read('meal_status'));
    if (!mounted || number != _readNumber) return;
    _acceptStatus(response);
  }

  void _verified(Json scan) {
    _isVerified = true;
    _verifiedMeal = scan['meal_type'].toString();
    _scannedEpoch =
        scan['scanned_epoch'] as int? ??
        DateTime.now().millisecondsSinceEpoch ~/ 1000;
    _qrData = null;
    _signedSlots.clear();
    if (_combined) {
      _store.receipt = (
        user: widget.netId,
        hostel: widget.hostelId,
        counterId: _cid,
        scan: scan,
      );
    }
  }

  void _acceptStatus(Json? res, {Json? decision}) {
    final valid = validCounter(res, widget.hostelId);
    final next = valid ? res : null;
    final failed = res != null && !valid;
    if (failed && _isVerified) {
      if (!_offline) setState(() => _offline = true);
      return;
    }
    if (_isVerified &&
        _offline &&
        next?['counter_id'] == _cid &&
        next?['status'] == 'open') {
      setState(() => _offline = false);
      return;
    }
    if (_status?['counter_id'] == next?['counter_id'] &&
        _status?['status'] == next?['status'] &&
        failed == _offline &&
        decision == null) {
      return;
    }
    setState(() {
      _session++;
      _scanNumber++;
      _status = next;
      _initialScan = _isOpen && decision == null;
      _offline = failed;
      _scanFailed = false;
      _generating = false;
      _isVerified = false;
      if (decision?["scanned"] != true) _restored = false;
      _slot = null;
      _qrData = null;
      _signedSlots.clear();
      if (_isOpen && decision != null) {
        if (decision['scanned'] == true) {
          _verified(decision);
        } else {
          _store.receipt = null;
        }
      }
    });
    if (_initialScan) _checkScan();
  }

  Future<void> _generate() async {
    if (!_isOpen || _verifying || _qrData != null || _isVerified) return;
    final session = _session;
    setState(() {
      _generating = true;
      _scanFailed = false;
    });
    try {
      await _refreshStatus();
      if (!mounted || session != _session || !_isOpen || _isVerified) return;
      await _checkScan(generate: true);
    } finally {
      if (mounted && session == _session) setState(() => _generating = false);
    }
  }

  Future<void> _checkScan({bool generate = false}) async {
    if (!_isOpen || _cid.isEmpty || _isVerified) return;
    final id = _cid;
    final request = ++_scanNumber;
    final scan =
        await (widget.readScan?.call(id) ??
            _httpJson(
              '$kApiBase/student/scan-status?hostel_id=${Uri.encodeQueryComponent(widget.hostelId)}&counter_id=${Uri.encodeQueryComponent(id)}&user_id=${Uri.encodeQueryComponent(widget.netId)}',
            ));
    if (!mounted || request != _scanNumber || !_isOpen || _cid != id) return;
    if (scan['_status'] == 200 && scan['counter_open'] == false) {
      // The CDN can still show an open counter for a few seconds after closing.
      // Never authorize a QR from a negative or superseded server decision.
      final fresh = scan['counter'];
      if (widget.readStatus == null &&
          _store.acceptEvent(fresh, widget.hostelId)) {
        return;
      }
      if (fresh is Json &&
          fresh['hostel_id'] == widget.hostelId &&
          (fresh['status'] == 'closed' || fresh['counter_id'] != id)) {
        _acceptStatus({...fresh, '_status': 200});
      } else {
        _acceptStatus({'_status': 0});
      }
      return;
    }
    if (_initialScan) setState(() => _initialScan = false);
    if (scan['_status'] != 200 ||
        scan['scanned'] is! bool ||
        (widget.readScan == null && scan['counter_open'] != true)) {
      setState(() {
        _scanFailed = true;
        _qrData = null;
        _slot = null;
      });
      return;
    }
    if (_scanFailed) setState(() => _scanFailed = false);
    if (scan['scanned'] == true) {
      setState(() => _verified(scan));
    } else if (generate && _generating && !_isVerified) {
      final ok = await _fetchSignedSlots(id);
      if (!mounted || request != _scanNumber || !_isOpen || _cid != id) return;
      if (!ok) {
        setState(() {
          _scanFailed = true;
          _qrData = null;
          _slot = null;
          _signedSlots.clear();
        });
        return;
      }
      _updateSlot();
    }
  }

  int _nowServerSec() =>
      (DateTime.now().millisecondsSinceEpoch ~/ 1000) + _clockOffsetSec;

  Future<bool> _fetchSignedSlots(String counterId) async {
    if (counterId.isEmpty || _fetchingSlots) return _signedSlots.isNotEmpty;
    _fetchingSlots = true;
    final session = _session;
    try {
      final res =
          await (widget.signToken?.call(counterId) ??
              _httpJson(
                '$kApiBase/student/token-activate',
                method: 'POST',
                body: {
                  'user_id': widget.netId,
                  'hostel_id': widget.hostelId,
                  'counter_id': counterId,
                },
              ));
      if (!mounted || session != _session || !_isOpen || _cid != counterId) {
        return false;
      }
      if (res['_status'] == 403 && res['counter_open'] == false) {
        _acceptStatus({'_status': 0});
        return false;
      }
      if (res['_status'] != 200 || res['slots'] is! List) {
        return false;
      }
      final serverEpoch = res['server_epoch'];
      if (serverEpoch is int) {
        final localSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        _clockOffsetSec = serverEpoch - localSec;
      }
      final nowSlot = _nowServerSec() ~/ 30;
      _signedSlots.removeWhere((k, _) => k < nowSlot - 1);
      var added = 0;
      for (final item in res['slots'] as List) {
        if (item is Map) {
          final slot = item['slot'];
          final sig = item['sig'];
          if (slot is int && sig is String && sig.isNotEmpty) {
            _signedSlots[slot] = sig;
            added++;
          }
        }
      }
      return added > 0;
    } finally {
      _fetchingSlots = false;
    }
  }

  bool get _isOpen =>
      (_status?['status'] ?? '').toString().toLowerCase() == 'open';

  void _updateSlot() {
    final nowSec = _nowServerSec();
    final slot = nowSec ~/ 30;
    final left = 30 - (nowSec % 30);
    final counterId = (_status?['counter_id'] ?? '').toString();
    // Proactively prefetch the next signed slot so 30s rotation has zero flicker.
    if (!_signedSlots.containsKey(slot + 1) &&
        !_fetchingSlots &&
        counterId.isNotEmpty) {
      unawaited(
        _fetchSignedSlots(counterId).then((_) {
          if (mounted && _qrData != null && !_isVerified) {
            _updateSlot();
          }
        }),
      );
    }
    if (_slot == slot && _qrData != null) {
      if (_secondsLeft != left) setState(() => _secondsLeft = left);
      return;
    }
    final sig = _signedSlots[slot];
    if (sig == null || sig.isEmpty) {
      if (!_fetchingSlots && counterId.isNotEmpty) {
        unawaited(
          _fetchSignedSlots(counterId).then((ok) {
            if (!mounted || _isVerified) return;
            if (ok) {
              _updateSlot();
            } else {
              setState(() {
                _scanFailed = true;
                _qrData = null;
                _slot = null;
              });
            }
          }),
        );
      }
      return;
    }
    _slot = slot;
    final payload = jsonEncode({
      'user_id': widget.netId,
      'hostel_id': widget.hostelId,
      'counter_id': counterId,
      'slot': slot,
      'sig': sig,
    });
    setState(() {
      _qrData = payload;
      _secondsLeft = left;
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDark = _isDarkTheme(context);
    final bgColor = isDark ? const Color(0xFF161618) : const Color(0xFFF0F2F5);
    final barColor = isDark ? const Color(0xFF1A1A1C) : const Color(0xFFE9EEF5);
    final fgColor = isDark ? const Color(0xFFF5F5F7) : const Color(0xFF0F172A);
    final meal = (_status?['meal'] ?? '').toString().toUpperCase();
    return Scaffold(
      backgroundColor: bgColor,
      appBar: AppBar(
        backgroundColor: barColor,
        foregroundColor: fgColor,
        elevation: 0,
        title: const Text('Mess Token'),
        actions: [
          IconButton(
            onPressed: _refreshStatus,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _combined && ((_status == null && !_offline) || _initialScan)
          ? const Center(
              child: CircularProgressIndicator(
                semanticsLabel: 'Checking token',
              ),
            )
          : SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.start,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Hand-drawn perforated meal ticket frame holding stub + QR/stamp
                  LayoutBuilder(
                    builder: (context, constraints) {
                      const ticketRatio = 358.0 / 541.0;
                      final w = constraints.maxWidth.clamp(280.0, 324.0);
                      final h = w / ticketRatio;
                      final left = w * 0.048;
                      final right = w * 0.045;
                      final tearY = h * 0.320;
                      final statusColor = _status == null
                          ? (isDark
                                ? const Color(0xFFB5B5BD)
                                : const Color(0xFF475569))
                          : _isOpen
                          ? const Color(0xFF22C55E)
                          : const Color(0xFFEF4444);

                      return Center(
                        child: SizedBox(
                          width: w,
                          height: h,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              // Ticket surface tinted softly to match app theme
                              Positioned(
                                left: left,
                                top: h * 0.025,
                                right: right,
                                bottom: h * 0.025,
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(14),
                                  child: ColoredBox(
                                    color: isDark
                                        ? const Color(0xFF1D1D21)
                                        : Colors.white,
                                  ),
                                ),
                              ),
                              // Top Stub: Hostel 360 + live counter status + Student ID
                              Positioned(
                                left: left + 16,
                                right: right + 16,
                                top: h * 0.045,
                                height: tearY - h * 0.06,
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Image.asset(
                                          'assets/h360_wordmark_blue.png',
                                          height: 18,
                                          fit: BoxFit.contain,
                                        ),
                                        const SizedBox(width: 6),
                                        const Text(
                                          '· MEAL PASS',
                                          style: TextStyle(
                                            color: Color(0xFF0078D4),
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.w800,
                                            letterSpacing: 1.1,
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 8),
                                    Text(
                                      _isOpen
                                          ? 'Counter OPEN${meal.isNotEmpty ? ' · $meal' : ''}'
                                          : _status == null
                                          ? (_offline
                                                ? 'Counter unavailable'
                                                : 'Checking counter…')
                                          : 'Counter CLOSED',
                                      textAlign: TextAlign.center,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: statusColor,
                                        fontSize: 17.5,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                    const SizedBox(height: 6),
                                    Text(
                                      'Student: ${widget.netId}',
                                      textAlign: TextAlign.center,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: isDark
                                            ? const Color(0xFFD1D5DB)
                                            : const Color(0xFF334155),
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              // Bottom Ticket Body: QR / Stamp / Hand-drawn illustration
                              Positioned(
                                left: left + 14,
                                right: right + 14,
                                top: tearY + 14,
                                bottom: h * 0.045,
                                child: _isVerified
                                    ? Center(
                                        child: Container(
                                          width: 220,
                                          height: 220,
                                          padding: const EdgeInsets.all(12),
                                          decoration: BoxDecoration(
                                            color: Colors.white,
                                            borderRadius: BorderRadius.circular(
                                              14,
                                            ),
                                          ),
                                          child: Builder(
                                            builder: (_) {
                                              final elapsed =
                                                  ((DateTime.now()
                                                                  .millisecondsSinceEpoch ~/
                                                              1000) -
                                                          _scannedEpoch)
                                                      .clamp(0, 999999);
                                              final isNonVeg =
                                                  _verifiedMeal == 'nonveg';
                                              final stampColor = isNonVeg
                                                  ? const Color(0xFFEA580C)
                                                  : const Color(0xFF16A34A);
                                              final mealLabel = isNonVeg
                                                  ? 'NON-VEG'
                                                  : 'VEG';
                                              return AnimatedSwitcher(
                                                duration: const Duration(
                                                  milliseconds: 420,
                                                ),
                                                switchInCurve:
                                                    Curves.easeOutBack,
                                                child: elapsed <= 120
                                                    ? Stack(
                                                        key: const ValueKey(
                                                          'stamped_qr',
                                                        ),
                                                        alignment:
                                                            Alignment.center,
                                                        children: [
                                                          Opacity(
                                                            opacity: 0.16,
                                                            child: QrImageView(
                                                              data: jsonEncode({
                                                                'receipt': _cid,
                                                              }),
                                                              padding:
                                                                  EdgeInsets
                                                                      .zero,
                                                            ),
                                                          ),
                                                          _CircularStampBadge(
                                                            label: mealLabel,
                                                            color: stampColor,
                                                          ),
                                                        ],
                                                      )
                                                    : Center(
                                                        key: const ValueKey(
                                                          'post_2min_check',
                                                        ),
                                                        child:
                                                            _AnimatedStrokeCheck(
                                                              color: const Color(
                                                                0xFF38BDF8,
                                                              ),
                                                              settled:
                                                                  _restored,
                                                            ),
                                                      ),
                                              );
                                            },
                                          ),
                                        ),
                                      )
                                    : (_qrData != null
                                          ? Center(
                                              child: Container(
                                                width: 220,
                                                height: 220,
                                                padding: const EdgeInsets.all(
                                                  12,
                                                ),
                                                decoration: BoxDecoration(
                                                  color: Colors.white,
                                                  borderRadius:
                                                      BorderRadius.circular(14),
                                                ),
                                                child: RepaintBoundary(
                                                  key: const ValueKey(
                                                    'live-qr',
                                                  ),
                                                  child: _AnimatedLiveQr(
                                                    data: _qrData!,
                                                  ),
                                                ),
                                              ),
                                            )
                                          : Column(
                                              mainAxisAlignment:
                                                  MainAxisAlignment.center,
                                              children: [
                                                Image.asset(
                                                  'assets/home_${_isOpen ? 'open' : 'closed'}_${isDark ? 'dark' : 'light'}.png',
                                                  width: 195,
                                                  height: 132,
                                                  fit: BoxFit.contain,
                                                ),
                                                const SizedBox(height: 14),
                                                Text(
                                                  _status == null
                                                      ? (_offline
                                                            ? 'Reconnecting…'
                                                            : 'Checking availability…')
                                                      : _isOpen
                                                      ? (_verifying
                                                            ? 'Checking scan status…'
                                                            : _scanFailed
                                                            ? 'Verification unavailable. Please retry.'
                                                            : 'Tap Generate QR when ready')
                                                      : 'Locked until counter opens',
                                                  textAlign: TextAlign.center,
                                                  style: TextStyle(
                                                    color: isDark
                                                        ? const Color(
                                                            0xFFD1D5DB,
                                                          )
                                                        : const Color(
                                                            0xFF374151,
                                                          ),
                                                    fontSize: 13.5,
                                                    fontWeight: FontWeight.w500,
                                                  ),
                                                ),
                                              ],
                                            )),
                              ),
                              // Hand-drawn perforated ticket double-stroke frame overlay
                              IgnorePointer(
                                child: Image.asset(
                                  'assets/ticket_frame_${isDark ? 'dark' : 'light'}.png',
                                  fit: BoxFit.fill,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                  if (_qrData != null) ...[
                    const SizedBox(height: 14),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        SizedBox(
                          width: 24,
                          height: 24,
                          child: Stack(
                            alignment: Alignment.center,
                            children: [
                              TweenAnimationBuilder<double>(
                                key: ValueKey(_secondsLeft),
                                tween: Tween(
                                  begin: _secondsLeft / 30.0,
                                  end: (_secondsLeft - 1).clamp(0, 30) / 30.0,
                                ),
                                duration: const Duration(milliseconds: 950),
                                builder: (context, val, _) =>
                                    CircularProgressIndicator(
                                      value: val,
                                      strokeWidth: 3.0,
                                      backgroundColor: isDark
                                          ? const Color(0xFF2E2E32)
                                          : const Color(0xFFD1D8E2),
                                      color: _secondsLeft <= 5
                                          ? const Color(0xFFEA580C)
                                          : const Color(0xFF0078D4),
                                    ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        Text(
                          'Refreshes in ${_secondsLeft}s',
                          style: TextStyle(
                            color: _secondsLeft <= 5
                                ? const Color(0xFFEA580C)
                                : (isDark
                                      ? const Color(0xFFE5E7EB)
                                      : const Color(0xFF1F2937)),
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 20),
                  ElevatedButton(
                    onPressed:
                        (_isOpen &&
                            !_isVerified &&
                            !_verifying &&
                            _qrData == null)
                        ? _generate
                        : null,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF16A34A),
                      foregroundColor: Colors.white,
                      disabledBackgroundColor: isDark
                          ? const Color(0xFF2A2A2A)
                          : const Color(0xFFE5E7EB),
                      disabledForegroundColor: isDark
                          ? const Color(0xFFC7CBD1)
                          : const Color(0xFF4B5563),
                      padding: const EdgeInsets.symmetric(vertical: 16),
                    ),
                    child: Text(
                      _isVerified
                          ? 'Already Verified'
                          : (_qrData != null
                                ? 'QR Active'
                                : (_isOpen
                                      ? (_verifying
                                            ? 'Verifying…'
                                            : 'Generate QR')
                                      : _status == null
                                      ? (_offline ? 'Offline' : 'Checking…')
                                      : 'Counter Closed')),
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (_isVerified && _offline)
                    const Text(
                      'Last verified result · Reconnecting…',
                      textAlign: TextAlign.center,
                    ),
                  if (_isVerified) ...[
                    const SizedBox(height: 22),
                    Column(
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Container(
                              width: 7,
                              height: 7,
                              decoration: BoxDecoration(
                                color: _verifiedMeal == 'nonveg'
                                    ? const Color(0xFFEA580C)
                                    : const Color(0xFF16A34A),
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              _formatElapsed(),
                              style: TextStyle(
                                color: isDark
                                    ? const Color(0xFFF5F5F7)
                                    : const Color(0xFF0F172A),
                                fontSize: 28,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 6.0,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: _verifiedMeal == 'nonveg'
                                ? const Color(0xFFEA580C)
                                : const Color(0xFF16A34A),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Text(
                            _verifiedMeal == 'nonveg' ? 'NON-VEG' : 'VEG',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 1.5,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
    );
  }
}

// ---------------------------------------------------------------------------
// Circular Seal Stamp (@hairline/stamp — colored ink over faded QR)
// ---------------------------------------------------------------------------
class _AnimatedLiveQr extends StatefulWidget {
  const _AnimatedLiveQr({required this.data});
  final String data;

  @override
  State<_AnimatedLiveQr> createState() => _AnimatedLiveQrState();
}

class _AnimatedLiveQrState extends State<_AnimatedLiveQr>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  List<List<bool>> _oldMatrix = const [];
  List<List<bool>> _newMatrix = const [];
  bool _isArrive = true;

  @override
  void initState() {
    super.initState();
    _newMatrix = _encode(widget.data);
    _oldMatrix = const [];
    _isArrive = true;
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 760),
    )..forward();
  }

  @override
  void didUpdateWidget(covariant _AnimatedLiveQr oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.data != widget.data) {
      final next = _encode(widget.data);
      _oldMatrix = _newMatrix;
      _newMatrix = next;
      _isArrive = _oldMatrix.length != _newMatrix.length;
      _ctrl.duration = Duration(milliseconds: _isArrive ? 760 : 560);
      if (MediaQuery.disableAnimationsOf(context)) {
        _ctrl.value = 1.0;
      } else {
        _ctrl.forward(from: 0);
      }
    }
  }

  List<List<bool>> _encode(String data) {
    final code = QrCode.fromData(
      data: data,
      errorCorrectLevel: QrErrorCorrectLevel.M,
    );
    final img = QrImage(code);
    final n = img.moduleCount;
    return List.generate(n, (r) => List.generate(n, (c) => img.isDark(r, c)));
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (context, _) => CustomPaint(
        painter: _LiveQrPainter(
          oldMatrix: _oldMatrix,
          newMatrix: _newMatrix,
          progress: _ctrl.value,
          isArrive: _isArrive,
          accentColor: const Color(0xFF0078D4),
        ),
      ),
    );
  }
}

class _LiveQrPainter extends CustomPainter {
  _LiveQrPainter({
    required this.oldMatrix,
    required this.newMatrix,
    required this.progress,
    required this.isArrive,
    required this.accentColor,
  });

  final List<List<bool>> oldMatrix;
  final List<List<bool>> newMatrix;
  final double progress;
  final bool isArrive;
  final Color accentColor;

  bool _isEye(int r, int c, int n) {
    final topLeft = r < 7 && c < 7;
    final topRight = r < 7 && c >= n - 7;
    final bottomLeft = r >= n - 7 && c < 7;
    return topLeft || topRight || bottomLeft;
  }

  double _nearestEyeDist(int r, int c, int n) {
    double dist(double er, double ec) =>
        math.sqrt((r - er) * (r - er) + (c - ec) * (c - ec));
    final d1 = dist(3, 3);
    final d2 = dist(3, (n - 4).toDouble());
    final d3 = dist((n - 4).toDouble(), 3);
    return math.min(d1, math.min(d2, d3));
  }

  @override
  void paint(Canvas canvas, Size size) {
    final n = newMatrix.length;
    if (n == 0) return;
    final tileSize = math.min(size.width, size.height) / n;
    final offsetX = (size.width - tileSize * n) / 2;
    final offsetY = (size.height - tileSize * n) / 2;
    final maxDist = math.max(1.0, n * 0.72);
    final inkPaint = Paint()..color = const Color(0xFF111111);
    final accentPaint = Paint()..color = accentColor;

    // 1. Arrive: 3 eyes open from 55% with overshoot (first 460ms)
    final eyeScale = isArrive
        ? (0.55 +
              0.45 *
                  Curves.easeOutBack.transform(
                    (progress / 0.6).clamp(0.0, 1.0),
                  ))
        : 1.0;

    for (var r = 0; r < n; r++) {
      for (var c = 0; c < n; c++) {
        final newDark = newMatrix[r][c];
        final isEye = _isEye(r, c, n);

        if (isEye) {
          if (!newDark) continue;
          final cx = offsetX + (c + 0.5) * tileSize;
          final cy = offsetY + (r + 0.5) * tileSize;
          final s = tileSize * eyeScale;
          canvas.drawRect(
            Rect.fromCenter(
              center: Offset(cx, cy),
              width: s + 0.35,
              height: s + 0.35,
            ),
            inkPaint,
          );
          continue;
        }

        final oldDark =
            (!isArrive && r < oldMatrix.length && c < oldMatrix[r].length)
            ? oldMatrix[r][c]
            : false;

        final changed = isArrive ? newDark : (oldDark != newDark);
        if (!changed) {
          if (newDark) {
            final cx = offsetX + (c + 0.5) * tileSize;
            final cy = offsetY + (r + 0.5) * tileSize;
            canvas.drawRect(
              Rect.fromCenter(
                center: Offset(cx, cy),
                width: tileSize + 0.35,
                height: tileSize + 0.35,
              ),
              inkPaint,
            );
          }
          continue;
        }

        // Staggered wave outward from the nearest corner eye
        final normDist = (_nearestEyeDist(r, c, n) / maxDist).clamp(0.0, 1.0);
        final delay = normDist * (isArrive ? 0.42 : 0.45);
        final span = isArrive ? 0.48 : 0.45;
        final localT = ((progress - delay) / span).clamp(0.0, 1.0);

        // Edge-on flip: cos goes 1 -> 0 -> -1 (switches face + flashes accent color at midpoint)
        final flip = math.cos(localT * math.pi);
        final showNew = localT >= 0.5;
        final darkNow = showNew ? newDark : oldDark;
        final widthFactor = flip.abs().clamp(0.0, 1.0);
        final isEdgeOn = widthFactor < 0.35;

        if (!darkNow && !isEdgeOn) continue;

        final cx = offsetX + (c + 0.5) * tileSize;
        final cy = offsetY + (r + 0.5) * tileSize;
        final w = (tileSize + 0.35) * math.max(widthFactor, 0.14);
        final h = tileSize + 0.35;
        canvas.drawRect(
          Rect.fromCenter(center: Offset(cx, cy), width: w, height: h),
          isEdgeOn ? accentPaint : inkPaint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _LiveQrPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.newMatrix != newMatrix ||
        oldDelegate.oldMatrix != oldMatrix ||
        oldDelegate.isArrive != isArrive;
  }
}

// ---------------------------------------------------------------------------
// Circular Seal Stamp (@hairline/stamp — colored ink over faded QR)
// ---------------------------------------------------------------------------
class _CircularStampBadge extends StatelessWidget {
  const _CircularStampBadge({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 1.12, end: 1.0),
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutBack,
      builder: (context, scale, child) =>
          Transform.scale(scale: scale, child: child),
      child: Transform.rotate(
        angle: -0.157, // -9 degrees
        child: Container(
          width: 168,
          height: 168,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: color, width: 4),
          ),
          padding: const EdgeInsets.all(6),
          child: Container(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: color, width: 1.5),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.check, color: color, size: 36),
                const SizedBox(height: 2),
                Text(
                  label,
                  style: TextStyle(
                    color: color,
                    fontSize: 22,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 1.4,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'VERIFIED',
                  style: TextStyle(
                    color: color,
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 2.2,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Post-2-min Stroke Checkmark (@hairline/live-qr scanned state)
// ---------------------------------------------------------------------------
class _AnimatedStrokeCheck extends StatefulWidget {
  const _AnimatedStrokeCheck({required this.color, this.settled = false});
  final bool settled;
  final Color color;

  @override
  State<_AnimatedStrokeCheck> createState() => _AnimatedStrokeCheckState();
}

class _AnimatedStrokeCheckState extends State<_AnimatedStrokeCheck>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 520),
      value: widget.settled ? 1 : 0,
    )..forward();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 120,
      height: 120,
      child: AnimatedBuilder(
        animation: _ctrl,
        builder: (context, _) => CustomPaint(
          painter: _CheckStrokePainter(
            progress: Curves.easeOutCubic.transform(_ctrl.value),
            color: widget.color,
          ),
        ),
      ),
    );
  }
}

class _CheckStrokePainter extends CustomPainter {
  _CheckStrokePainter({required this.progress, required this.color});
  final double progress;
  final Color color;

  // Pixelated QR-tile checkmark coordinates matching @hairline/live-qr
  static const List<(int, int)> _tiles = [
    // Short left downward stroke (stroke order)
    (2, 9), (3, 9), (2, 10), (3, 10), (4, 10),
    (3, 11), (4, 11), (5, 11),
    (4, 12), (5, 12), (6, 12),
    (5, 13), (6, 13), (7, 13),
    (6, 14), (7, 14),
    // Right upward stroke (stroke order)
    (7, 12), (8, 12), (8, 13),
    (8, 11), (9, 11), (9, 12),
    (9, 10), (10, 10), (10, 11),
    (10, 9), (11, 9), (11, 10),
    (11, 8), (12, 8), (12, 9),
    (12, 7), (13, 7), (13, 8),
    (13, 6), (14, 6), (14, 7),
    (14, 5), (15, 5), (15, 6),
    (15, 4), (16, 4), (16, 5),
    (16, 3), (17, 3), (17, 4),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    const grid = 20.0;
    final tile = math.min(size.width, size.height) / grid;
    final ox = (size.width - tile * grid) / 2;
    final oy = (size.height - tile * grid) / 2;
    final paint = Paint()..color = color;
    final total = _tiles.length;

    for (var i = 0; i < total; i++) {
      final start = (i / total) * 0.65;
      final localT = ((progress - start) / 0.35).clamp(0.0, 1.0);
      if (localT <= 0) continue;
      final scale = Curves.easeOutBack.transform(localT);
      final (col, row) = _tiles[i];
      final cx = ox + (col + 0.5) * tile;
      final cy = oy + (row + 0.5) * tile;
      final s = tile * 0.88 * scale;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset(cx, cy), width: s, height: s),
          Radius.circular(tile * 0.18),
        ),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _CheckStrokePainter oldDelegate) =>
      oldDelegate.progress != progress;
}

// ---------------------------------------------------------------------------
// 2. Counter Portal (scan student ID)
// ---------------------------------------------------------------------------
class CounterPortal extends StatefulWidget {
  const CounterPortal({super.key, required this.netId, required this.hostelId});
  final String netId;
  final String hostelId;

  @override
  State<CounterPortal> createState() => _CounterPortalState();
}

class _CounterPortalState extends State<CounterPortal>
    with ForegroundSync<CounterPortal> {
  late final String _mealType;
  final MobileScannerController _scannerCtrl = MobileScannerController(
    formats: const [BarcodeFormat.qrCode],
    detectionTimeoutMs: 180,
  );
  StreamSubscription<RemoteMessage>? _fcmSub;

  int _tabIndex = 0; // 0 = Scan, 1 = History (this device only)
  bool _counterOpen = false;
  bool _loadingStatus = true;
  String _activeCounterId = '';
  bool _busy = false;
  String _lastRaw = '';
  DateTime _lastScanAt = DateTime.fromMillisecondsSinceEpoch(0);

  String _resultColor = '';
  String _resultTitle = '';
  String _resultUser = '';
  String _resultMessage = '';
  int _resultSeq = 0;
  bool _showCamTick = false;
  Timer? _tickHideTimer;
  final List<Map<String, String>> _localHistory = [];

  @override
  void initState() {
    super.initState();
    _mealType = widget.netId.toLowerCase() == 'nonveg' ? 'nonveg' : 'veg';
    watch(_snapshots.counter, _applyCounter);
    _loadActiveCounter();
    repeat(5, _loadActiveCounter);
    _listenCounterUpdates();
  }

  Future<void> _listenCounterUpdates() async {
    try {
      _fcmSub = FirebaseMessaging.onMessage.listen((msg) {
        if ((msg.data['event'] ?? '') == 'status_updated' && mounted) {
          if (!_snapshots.acceptEvent(
            msg.data['counter_snapshot'],
            widget.hostelId,
          )) {
            pushed(_loadActiveCounter);
          }
        }
      });
      await FirebaseMessaging.instance.subscribeToTopic(
        'hostel_${widget.hostelId}',
      );
    } catch (_) {}
  }

  bool _unavailable = false;
  Future<void> _loadActiveCounter() async {
    await _snapshots.read('meal_status');
  }

  void _applyCounter(Json? res) {
    if (res == null || !validCounter(res, widget.hostelId)) {
      setState(() {
        _loadingStatus = res == null;
        _unavailable = res != null;
        _counterOpen = false;
        _activeCounterId = '';
        _showCamTick = false;
        _resultColor = '';
        _lastRaw = '';
      });
      return;
    }
    if (!_unavailable &&
        !_loadingStatus &&
        res['_status'] == 200 &&
        _activeCounterId == res['counter_id'] &&
        _counterOpen == (res['status'] == 'open')) {
      return;
    }
    setState(() {
      _unavailable = false;
      _loadingStatus = false;
      if (res['_status'] == 200 &&
          (_activeCounterId != res['counter_id'] || res['status'] != 'open')) {
        _showCamTick = false;
        _resultColor = '';
        _lastRaw = '';
        _resultTitle = _resultMessage = _resultUser = _resultColor = '';
      }
      if (res['_status'] == 200) {
        _counterOpen = (res['status'] ?? '').toString().toLowerCase() == 'open';
        _activeCounterId = (res['counter_id'] ?? '').toString();
      }
    });
  }

  @override
  void dispose() {
    _tickHideTimer?.cancel();
    _fcmSub?.cancel();
    _scannerCtrl.dispose();
    super.dispose();
  }

  Color _badgeColor(String code) => switch (code.toUpperCase()) {
    'GREEN' => const Color(0xFF16A34A),
    'ORANGE' => const Color(0xFFEA580C),
    'MAYA_BLUE' => const Color(0xFF38BDF8),
    'UNKNOWN' => const Color(0xFF64748B),
    _ => const Color(0xFFDC2626),
  };

  void _showResult(
    String color,
    String title,
    String user,
    String message, {
    bool saveHistory = false,
  }) {
    final now = DateTime.now();
    final timeStr =
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}:${now.second.toString().padLeft(2, '0')}';
    setState(() {
      _resultColor = color;
      _resultTitle = title;
      _resultUser = user;
      _resultMessage = message;
      _resultSeq++;
      if (saveHistory) {
        if (_localHistory.length >= 500) _localHistory.removeLast();
        _localHistory.insert(0, {
          'user_id': user,
          'meal_type': _mealType.toUpperCase(),
          'color': color,
          'status': title,
          'message': message,
          'time': timeStr,
        });
      }
    });
  }

  Future<void> _onDetect(BarcodeCapture capture) async {
    if (!_counterOpen || _busy) return;
    String? raw;
    for (final b in capture.barcodes) {
      if (b.rawValue != null && b.rawValue!.isNotEmpty) {
        raw = b.rawValue!;
        break;
      }
    }
    if (raw == null) return;

    // Keep tick alive while camera stays pointed at the same verified QR
    if (_showCamTick && raw == _lastRaw) {
      _tickHideTimer?.cancel();
      _tickHideTimer = Timer(const Duration(milliseconds: 650), () {
        if (mounted) setState(() => _showCamTick = false);
      });
      return;
    }
    if (_showCamTick) setState(() => _showCamTick = false);
    // 2.2s cooldown for the exact same QR so the camera stays open without spamming
    final now = DateTime.now();
    if (raw == _lastRaw && now.difference(_lastScanAt).inMilliseconds < 2200) {
      return;
    }
    _lastRaw = raw;
    _lastScanAt = now;
    setState(() {
      _busy = true;
      _resultColor = "";
    });

    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        _showResult('RED', 'INVALID QR', '-', 'Unrecognized QR code');
        return;
      }
      final uid = (decoded['user_id'] ?? '').toString().trim();
      final hid = (decoded['hostel_id'] ?? '').toString().trim();
      final cid = (decoded['counter_id'] ?? '').toString().trim();
      final slotVal = decoded['slot'];
      final sig = (decoded['sig'] ?? '').toString().trim();

      if (uid.isEmpty ||
          hid != widget.hostelId ||
          cid.isEmpty ||
          cid != _activeCounterId ||
          slotVal is! int) {
        _showResult(
          'RED',
          'INVALID QR',
          uid,
          'Use a live token for this counter',
        );
        return;
      }
      {
        final currentSlot = DateTime.now().millisecondsSinceEpoch ~/ 30000;
        if ((currentSlot - slotVal).abs() > 1) {
          _showResult(
            'RED',
            'QR EXPIRED',
            uid,
            'Old screenshot — ask student for live QR',
          );
          return;
        }
        if (sig.isEmpty) {
          _showResult(
            'RED',
            'INVALID QR',
            uid,
            'Missing QR signature',
          );
          return;
        }
      }

      final res = await _httpJson(
        '$kApiBase/admin/counter/scan',
        method: 'POST',
        body: {
          'counter_id': cid,
          'hostel_id': widget.hostelId,
          'user_id': uid,
          'meal_type': _mealType,
          'scanned_by': widget.netId,
          'slot': slotVal,
          if (sig.isNotEmpty) 'sig': sig,
        },
      );
      if (!mounted) return;
      if (!_counterOpen || cid != _activeCounterId) return;
      if (res['status'] == null || res['color'] == null) {
        _showResult(
          'UNKNOWN',
          'Scan unconfirmed',
          uid,
          'Please scan again when connected',
        );
        return;
      }
      if (res['status'] == 'CLOSED') pushed(_loadActiveCounter);
      final color = (res['color'] ?? 'RED').toString().toUpperCase();
      final status = (res['status'] ?? 'INVALID').toString();
      final message = (res['message'] ?? res['error'] ?? '').toString();
      if (color == 'GREEN' || color == 'ORANGE') {
        _tickHideTimer?.cancel();
        setState(() => _showCamTick = true);
        _tickHideTimer = Timer(const Duration(milliseconds: 650), () {
          if (mounted) setState(() => _showCamTick = false);
        });
      }
      _showResult(color, status, uid, message, saveHistory: true);
    } catch (_) {
      if (mounted) {
        _showResult('RED', 'INVALID QR', '-', 'Could not read QR data');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _buildScanTab() {
    if (_unavailable) {
      return const Center(
        child: Text(
          'Counter unavailable. Reconnecting…',
          style: TextStyle(color: Colors.white),
        ),
      );
    }
    if (_loadingStatus) {
      return const Center(
        child: CircularProgressIndicator(color: Color(0xFF0078D4)),
      );
    }
    if (!_counterOpen) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.lock_outline,
                size: 72,
                color: Color(0xFFEF4444),
              ),
              const SizedBox(height: 16),
              const Text(
                'Counter Closed',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 24,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Scanning is locked until Mess Admin opens the counter.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Color(0xFFB5B5BD), fontSize: 14),
              ),
              const SizedBox(height: 20),
              ElevatedButton.icon(
                onPressed: _loadActiveCounter,
                icon: const Icon(Icons.refresh),
                label: const Text('Check Status'),
              ),
            ],
          ),
        ),
      );
    }

    final scannerAccent = _mealType == 'veg'
        ? const Color(0xFF16A34A)
        : const Color(0xFFEA580C);

    return Column(
      children: [
        const SizedBox(height: 16),
        // UPI-style always-on square camera scan box
        Center(
          child: Container(
            width: 270,
            height: 270,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: scannerAccent, width: 3.5),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  MobileScanner(controller: _scannerCtrl, onDetect: _onDetect),
                  if (_showCamTick)
                    Center(
                      child: Container(
                        width: 96,
                        height: 96,
                        decoration: const BoxDecoration(
                          color: Color(0xFF16A34A),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.check,
                          color: Colors.white,
                          size: 56,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Text(
          '${_mealType == 'veg' ? 'VEG' : 'NON-VEG'} SCANNER  ·  Camera Active',
          style: TextStyle(
            color: scannerAccent,
            fontSize: 13,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.8,
          ),
        ),
        const SizedBox(height: 20),
        // Animated Last Scanned Result Banner
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: AnimatedSwitcher(
            key: ValueKey(_busy),
            duration: const Duration(milliseconds: 280),
            switchInCurve: Curves.easeOutBack,
            transitionBuilder: (child, anim) => FadeTransition(
              opacity: anim,
              child: ScaleTransition(
                scale: Tween<double>(begin: 0.9, end: 1.0).animate(anim),
                child: child,
              ),
            ),
            child: _resultColor.isEmpty
                ? Container(
                    key: const ValueKey('idle'),
                    width: double.infinity,
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: const Color(0xFF292929),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: const Color(0xFF3D3D3D)),
                    ),
                    child: Text(
                      _busy
                          ? 'Checking token…'
                          : 'Point camera at student QR code',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Color(0xFFB5B5BD), fontSize: 15),
                    ),
                  )
                : Container(
                    key: ValueKey('res_$_resultSeq'),
                    width: double.infinity,
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: _badgeColor(_resultColor),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Column(
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              _resultColor == 'GREEN' ||
                                      _resultColor == 'ORANGE'
                                  ? Icons.check_circle
                                  : Icons.error_outline,
                              color: Colors.white,
                              size: 26,
                            ),
                            const SizedBox(width: 8),
                            Text(
                              _resultTitle,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 22,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ],
                        ),
                        if (_resultUser.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Text(
                            _resultUser,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                        const SizedBox(height: 4),
                        Text(
                          _resultMessage,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 13.5,
                          ),
                        ),
                      ],
                    ),
                  ),
          ),
        ),
      ],
    );
  }

  Widget _buildHistoryTab() {
    return Column(
      children: [
        Container(
          width: double.infinity,
          margin: const EdgeInsets.all(16),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: const Color(0xFF292929),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFF3D3D3D)),
          ),
          child: Text(
            'Total Scans on This Device: ${_localHistory.length}',
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 17,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        Expanded(
          child: _localHistory.isEmpty
              ? const Center(child: Text('No scans on this device yet'))
              : ListView.separated(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  itemCount: _localHistory.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (_, i) {
                    final h = _localHistory[i];
                    final c = _badgeColor(h['color'] ?? 'RED');
                    return ListTile(
                      leading: CircleAvatar(backgroundColor: c, radius: 10),
                      title: Text('${h['user_id']} · ${h['status']}'),
                      subtitle: Text(h['message'] ?? ''),
                      trailing: Text(h['time'] ?? ''),
                    );
                  },
                ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF161618),
      appBar: AppBar(
        backgroundColor: const Color(0xFF1E293B),
        foregroundColor: Colors.white,
        title: Text('${_mealType == 'veg' ? 'Veg' : 'Non-Veg'} Scanner'),
        actions: [
          IconButton(
            onPressed: _loadActiveCounter,
            icon: const Icon(Icons.refresh),
          ),
          IconButton(
            onPressed: () => _logout(context),
            icon: const Icon(Icons.logout),
          ),
        ],
      ),
      body: _tabIndex == 0 ? _buildScanTab() : _buildHistoryTab(),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tabIndex,
        onDestinationSelected: (i) => setState(() => _tabIndex = i),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.qr_code_scanner),
            label: 'Scan',
          ),
          NavigationDestination(icon: Icon(Icons.history), label: 'History'),
        ],
      ),
    );
  }
}

class _QrCameraScanPage extends StatefulWidget {
  const _QrCameraScanPage();

  @override
  State<_QrCameraScanPage> createState() => _QrCameraScanPageState();
}

class _QrCameraScanPageState extends State<_QrCameraScanPage> {
  bool _handled = false;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Scan Student QR')),
      body: MobileScanner(
        onDetect: (capture) {
          if (_handled) return;
          for (final barcode in capture.barcodes) {
            final value = barcode.rawValue;
            if (value != null && value.isNotEmpty) {
              _handled = true;
              Navigator.of(context).pop(value);
              return;
            }
          }
        },
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 3. Mess Admin Portal (matches terminal workflow: Menu Service & Counter Service)
// ---------------------------------------------------------------------------
// ---------------------------------------------------------------------------
// Adobe Spectrum Dark Theme Tokens
// ---------------------------------------------------------------------------
class _Spectrum {
  static const bg = Color(0xFF181818);
  static const surface = Color(0xFF222222);
  static const surfaceAlt = Color(0xFF2A2A2A);
  static const border = Color(0xFF383838);
  static const blue = Color(0xFF1473E6);
  static const green = Color(0xFF2D9D78);
  static const orange = Color(0xFFE68619);

  static const textPrimary = Color(0xFFEFEFEF);
  static const textSecondary = Color(0xFFB3B3B3);
  static const textMuted = Color(0xFF808080);
}

class MessAdminPortal extends StatefulWidget {
  const MessAdminPortal({
    super.key,
    required this.netId,
    required this.hostelId,
  });
  final String netId;
  final String hostelId;

  @override
  State<MessAdminPortal> createState() => _MessAdminPortalState();
}

class _MessAdminPortalState extends State<MessAdminPortal>
    with ForegroundSync<MessAdminPortal> {
  bool _counterOpen = false;
  String _activeMeal = '';
  String? _unknown = 'Checking counter…';
  StreamSubscription<RemoteMessage>? _counterEvents;

  Future<void> _listen() async {
    try {
      _counterEvents = FirebaseMessaging.onMessage.listen((msg) {
        if (mounted &&
            msg.data['event'] == 'status_updated' &&
            !_snapshots.acceptEvent(
              msg.data['counter_snapshot'],
              widget.hostelId,
            )) {
          pushed(_loadStatus);
        }
      });
      await FirebaseMessaging.instance.subscribeToTopic(
        'hostel_${widget.hostelId}',
      );
    } catch (_) {
      // The scheduled read remains active without messaging support.
    }
  }

  @override
  void dispose() {
    _counterEvents?.cancel();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _listen();
    watch(_snapshots.counter, _applyStatus);
    _loadStatus();
    repeat(6, _loadStatus);
  }

  Future<void> _loadStatus() async {
    await _snapshots.read('meal_status');
  }

  void _applyStatus(Json? res) {
    if (res == null || !validCounter(res, widget.hostelId)) {
      setState(() {
        _unknown = res == null ? 'Checking counter…' : 'Counter unavailable';
        _counterOpen = false;
      });
      return;
    }
    setState(() {
      _unknown = null;
      _counterOpen = (res['status'] ?? '').toString().toLowerCase() == 'open';
      _activeMeal = (res['meal'] ?? '').toString().toUpperCase();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Mess Admin'),
        actions: [
          IconButton(onPressed: _loadStatus, icon: const Icon(Icons.refresh)),
          IconButton(
            onPressed: () => _logout(context),
            icon: const Icon(Icons.logout),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          fluent.InfoBar(
            title: Text(
              _unknown ??
                  (_counterOpen
                      ? 'Counter LIVE${_activeMeal.isNotEmpty ? ' · $_activeMeal' : ''}'
                      : 'Counter CLOSED · Standby'),
            ),
            content: Text('${widget.hostelId}  •  ${widget.netId}'),
            severity: _counterOpen
                ? fluent.InfoBarSeverity.success
                : fluent.InfoBarSeverity.info,
          ),
          const SizedBox(height: 16),
          Card(
            child: ListTile(
              leading: const Icon(
                Icons.restaurant_menu,
                color: Color(0xFF0078D4),
              ),
              title: const Text('Menu Service'),
              subtitle: const Text(
                'Edit weekly menu, overrides, timings & broadcast notices',
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => MessMenuServicePage(
                    netId: widget.netId,
                    hostelId: widget.hostelId,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Card(
            child: ListTile(
              leading: Icon(
                Icons.qr_code_scanner,
                color: _unknown != null
                    ? Colors.grey
                    : _counterOpen
                    ? const Color(0xFF107C10)
                    : const Color(0xFFF7630C),
              ),
              title: const Text('Counter Service'),
              subtitle: Text(
                _unknown ??
                    (_counterOpen
                        ? 'Serving now — tap to manage or close counter'
                        : 'Start meal counter, unlock student QRs & reports'),
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () async {
                await Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => MessCounterServicePage(
                      netId: widget.netId,
                      hostelId: widget.hostelId,
                    ),
                  ),
                );
                _loadStatus();
              },
            ),
          ),
        ],
      ),
    );
  }
}

class MessMenuServicePage extends StatelessWidget {
  const MessMenuServicePage({
    super.key,
    required this.netId,
    required this.hostelId,
  });
  final String netId;
  final String hostelId;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _Spectrum.bg,
      appBar: AppBar(
        backgroundColor: _Spectrum.surface,
        foregroundColor: _Spectrum.textPrimary,
        elevation: 0,
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1, color: _Spectrum.border),
        ),
        title: const Text(
          'Menu Service',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          _subCard(
            context,
            icon: Icons.edit_calendar,
            accent: _Spectrum.blue,
            title: 'Menu Editor',
            subtitle: 'Permanent weekly menu, today-only overrides, Veg/Egg/Non-Veg tags & meal times',
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) =>
                    MessMenuChangePage(netId: netId, hostelId: hostelId),
              ),
            ),
          ),
          const SizedBox(height: 12),
          _subCard(
            context,
            icon: Icons.campaign_outlined,
            accent: _Spectrum.orange,
            title: 'Notice Broadcast',
            subtitle:
                'Send instant high-priority push notifications to all students',
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) =>
                    MessNoticePage(netId: netId, hostelId: hostelId),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _subCard(
    BuildContext context, {
    required IconData icon,
    required Color accent,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return Material(
      color: _Spectrum.surface,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: _Spectrum.border),
          ),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: const Color(0xFF1F1F1F),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: _Spectrum.border),
                ),
                child: Icon(icon, color: _Spectrum.textPrimary, size: 20),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        color: _Spectrum.textPrimary,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      style: const TextStyle(
                        color: _Spectrum.textSecondary,
                        fontSize: 12.5,
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right, color: _Spectrum.textMuted),
            ],
          ),
        ),
      ),
    );
  }
}

class MessMenuChangePage extends StatefulWidget {
  const MessMenuChangePage({
    super.key,
    required this.netId,
    required this.hostelId,
  });
  final String netId;
  final String hostelId;

  @override
  State<MessMenuChangePage> createState() => _MessMenuChangePageState();
}

class _MessMenuChangePageState extends State<MessMenuChangePage>
    with ForegroundSync<MessMenuChangePage> {
  static const _days = [
    'monday',
    'tuesday',
    'wednesday',
    'thursday',
    'friday',
    'saturday',
    'sunday',
  ];
  static const _meals = ['breakfast', 'lunch', 'snacks', 'dinner'];

  String _day = _days[DateTime.now().weekday - 1];
  String _meal = _currentMealByTime();
  List<String> _items = [];
  final _timeCtrl = TextEditingController();
  bool _isOverride = false;
  bool _loading = false;
  String _status = '';

  @override
  void initState() {
    super.initState();
    _loadItems(refresh: true);
    repeat(30, () {
      if (!_saving && !_dirty && !_loading) _loadItems(refresh: true);
    });
  }

  @override
  void dispose() {
    _timeCtrl.dispose();
    super.dispose();
  }

  int _loadVersion = 0;
  bool _saving = false;
  bool _loaded = false;
  bool _dirty = false;
  Future<void> _loadItems({bool refresh = false}) async {
    final version = ++_loadVersion;
    if (!refresh) _dirty = false;
    final previous = _snapshots.cached('menu');
    if (previous != null && !_dirty && (!refresh || !_loaded)) {
      _displayMeal(previous);
    }
    if (previous != null && !refresh) return;
    if (previous == null) {
      setState(() {
        _loading = true;
        _status = '';
      });
    }
    final res = await _snapshots.read('menu');
    if (!mounted || version != _loadVersion || _dirty || _saving) return;
    if (res['_status'] != 200) {
      setState(() {
        _loading = false;
        _status = 'Error loading menu';
      });
      return;
    }
    if (!identical(res, previous) || _status == 'Error loading menu') {
      _displayMeal(res);
    }
  }

  void _displayMeal(Json res) {
    _loaded = true;
    _status = '';
    final now = DateTime.now();
    final todayStr =
        '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    final todayWd = _days[now.weekday - 1];
    final overrides = (res['overrides'] as Map<String, dynamic>?) ?? {};
    final weekly = (res['weekly'] as Map<String, dynamic>?) ?? {};

    List<dynamic> rawItems = [];
    String? mealTime;
    bool overrideFound = false;
    if (_day == todayWd &&
        (overrides[todayStr] as Map<String, dynamic>?)?.containsKey(_meal) ==
            true) {
      rawItems = (overrides[todayStr][_meal]['items'] as List<dynamic>?) ?? [];
      mealTime = overrides[todayStr][_meal]['time']?.toString();
      overrideFound = true;
    } else {
      rawItems = (weekly[_day]?[_meal]?['items'] as List<dynamic>?) ?? [];
      mealTime = weekly[_day]?[_meal]?['time']?.toString();
    }

    _timeCtrl.text = mealTime ?? '';
    setState(() {
      _items = rawItems.map((e) => e.toString()).toList();
      _isOverride = overrideFound;
      _loading = false;
    });
  }

  Future<void> _editItem(int index) async {
    final result = await showDialog<Map<String, String>>(
      context: context,
      builder: (_) => _ItemEditorDialog(
        title: 'Edit Item #${index + 1}',
        initialText: _items[index],
        confirmLabel: 'Update',
        allowDelete: true,
      ),
    );
    if (!mounted || result == null) return;
    _dirty = true;
    if (result['action'] == 'delete') {
      setState(() => _items.removeAt(index));
    } else if (result['action'] == 'save' &&
        (result['text'] ?? '').trim().isNotEmpty) {
      setState(() => _items[index] = result['text']!.trim());
    }
  }

  Future<void> _addItem() async {
    final result = await showDialog<Map<String, String>>(
      context: context,
      builder: (_) => const _ItemEditorDialog(
        title: 'Add Menu Item',
        initialText: '',
        confirmLabel: 'Add',
        allowDelete: false,
      ),
    );
    if (!mounted || result == null) return;
    if (result['action'] == 'save' &&
        (result['text'] ?? '').trim().isNotEmpty) {
      _dirty = true;
      setState(() => _items.add(result['text']!.trim()));
    }
  }

  Future<void> _pickMealTime() async {
    final start = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.now(),
      helpText: 'Select Start Time',
    );
    if (start == null || !mounted) return;
    final end = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: (start.hour + 2) % 24, minute: start.minute),
      helpText: 'Select End Time',
    );
    if (end == null || !mounted) return;
    _dirty = true;
    setState(
      () =>
          _timeCtrl.text = '${start.format(context)} – ${end.format(context)}',
    );
  }

  Future<void> _saveWithPrompt() async {
    final mode = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _Spectrum.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: const BorderSide(color: _Spectrum.border),
        ),
        title: const Text(
          'Save Menu Changes',
          style: TextStyle(color: _Spectrum.textPrimary, fontSize: 17),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            OutlinedButton(
              style: OutlinedButton.styleFrom(
                foregroundColor: _Spectrum.textPrimary,
                side: const BorderSide(color: _Spectrum.blue),
                padding: const EdgeInsets.all(14),
                alignment: Alignment.centerLeft,
              ),
              onPressed: () => Navigator.pop(ctx, 'permanent'),
              child: const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Permanent Change',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  SizedBox(height: 2),
                  Text(
                    'Updates the weekly schedule permanently',
                    style: TextStyle(
                      color: _Spectrum.textSecondary,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            OutlinedButton(
              style: OutlinedButton.styleFrom(
                foregroundColor: _Spectrum.textPrimary,
                side: const BorderSide(color: _Spectrum.orange),
                padding: const EdgeInsets.all(14),
                alignment: Alignment.centerLeft,
              ),
              onPressed: _day == _days[DateTime.now().weekday - 1]
                  ? () => Navigator.pop(ctx, 'override')
                  : null,
              child: const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Temporary Change (Today Only)',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  SizedBox(height: 2),
                  Text(
                    'Reverts to permanent menu tomorrow',
                    style: TextStyle(
                      color: _Spectrum.textSecondary,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    if (!mounted || mode == null || _saving) return;
    final version = _loadVersion;

    final body = <String, dynamic>{
      'hostel_id': widget.hostelId,
      'mode': mode,
      'meal': _meal,
      'items': List<String>.of(_items),
      if (_timeCtrl.text.trim().isNotEmpty) 'time': _timeCtrl.text.trim(),
      'updated_by': widget.netId,
    };
    if (mode == 'permanent') {
      body['weekday'] = _day;
    } else {
      final now = DateTime.now();
      body['date'] =
          '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    }

    setState(() {
      _saving = true;
      _status = 'Saving menu…';
    });
    final res = await _httpJson(
      '$kApiBase/admin/menu',
      method: 'POST',
      body: body,
    );
    if (res['_status'] == 200) {
      final now = DateTime.now();
      _snapshots.savedMeal(
        body,
        '${res['updated_at']}',
        now.toIso8601String().substring(0, 10),
        _days[now.weekday - 1],
      );
    }
    if (!mounted) return;
    setState(() {
      _saving = false;
      if (version != _loadVersion) return;
      if (res['_status'] == 200) {
        _dirty = false;
        _status = mode == 'permanent'
            ? 'Saved permanently ($_day · $_meal)'
            : 'Saved temporary override for today';
        _isOverride = mode == 'override';
      } else {
        _status = 'Error: ${res['error'] ?? res}';
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final dayIdx = _days.indexOf(_day);
    final dayLabel = _day[0].toUpperCase() + _day.substring(1);

    return Scaffold(
      backgroundColor: const Color(0xFF1F1F1F),
      appBar: AppBar(
        backgroundColor: const Color(0xFF242424),
        foregroundColor: Colors.white,
        elevation: 0,
        title: const Text(
          'Menu Editor',
          style: TextStyle(fontSize: 19, fontWeight: FontWeight.w600),
        ),
        actions: [
          IconButton(
            onPressed: _saving || _dirty
                ? null
                : () => _loadItems(refresh: true),
            icon: const Icon(Icons.refresh, color: Colors.white),
          ),
        ],
      ),
      body: Column(
        children: [
          // Day Selector Bar (Fluent 2 Dark)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
            child: Container(
              height: 50,
              decoration: BoxDecoration(
                color: const Color(0xFF292929),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFF3D3D3D)),
              ),
              child: Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.chevron_left, color: Colors.white),
                    onPressed: () {
                      setState(() => _day = _days[(dayIdx + 6) % 7]);
                      _loadItems();
                    },
                  ),
                  Expanded(
                    child: Center(
                      child: Text(
                        dayLabel,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.chevron_right, color: Colors.white),
                    onPressed: () {
                      setState(() => _day = _days[(dayIdx + 1) % 7]);
                      _loadItems();
                    },
                  ),
                ],
              ),
            ),
          ),
          // Meal Selector Bar (Fluent 2 Brand Blue)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Row(
              children: _meals.map((meal) {
                final selected = meal == _meal;
                final label = meal[0].toUpperCase() + meal.substring(1);
                return Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    child: InkWell(
                      onTap: () {
                        setState(() => _meal = meal);
                        _loadItems();
                      },
                      borderRadius: BorderRadius.circular(6),
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        decoration: BoxDecoration(
                          color: selected
                              ? const Color(0xFF0078D4)
                              : const Color(0xFF292929),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: selected
                                ? const Color(0xFF0078D4)
                                : const Color(0xFF3D3D3D),
                          ),
                        ),
                        child: Text(
                          label,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: selected
                                ? Colors.white
                                : const Color(0xFFD6D6D6),
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
          // Single Clean Spacious Menu Card (Fluent 2 Dark)
          Expanded(
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: 16),
              decoration: BoxDecoration(
                color: const Color(0xFF292929),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFF3D3D3D)),
              ),
              child: Column(
                children: [
                  if (_loaded)
                    InkWell(
                      onTap: _saving ? null : _pickMealTime,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              '${_meal.toUpperCase()}  ·  ${_timeCtrl.text.trim().isEmpty ? 'Set Time' : _timeCtrl.text.trim()}',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Row(
                              children: [
                                if (_isOverride)
                                  Container(
                                    margin: const EdgeInsets.only(right: 8),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFC2410C),
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: const Text(
                                      'TEMP',
                                      style: TextStyle(
                                        color: Colors.white,
                                        fontSize: 10,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                const Icon(
                                  Icons.access_time,
                                  color: Color(0xFF0078D4),
                                  size: 18,
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  const Divider(color: Color(0xFF3D3D3D), height: 1),
                  Expanded(
                    child: _loading
                        ? const Center(
                            child: CircularProgressIndicator(
                              color: Color(0xFF0078D4),
                            ),
                          )
                        : !_loaded
                        ? const Center(
                            child: Text(
                              'Menu unavailable',
                              style: TextStyle(color: Colors.white),
                            ),
                          )
                        : _items.isEmpty
                        ? const Center(
                            child: Text(
                              'No items — tap Add Item below',
                              style: TextStyle(color: Color(0xFFD6D6D6)),
                            ),
                          )
                        : ListView.separated(
                            padding: const EdgeInsets.only(bottom: 12),
                            itemCount: _items.length,
                            separatorBuilder: (_, _) => const Divider(
                              color: Color(0xFF3D3D3D),
                              height: 1,
                              indent: 16,
                              endIndent: 16,
                            ),
                            itemBuilder: (_, i) {
                              final (label, diet) = _parseDiet(_items[i]);
                              return InkWell(
                                onTap: () => _editItem(i),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                    vertical: 15,
                                  ),
                                  child: Row(
                                    children: [
                                      _dietDotIcon(diet),
                                      const SizedBox(width: 14),
                                      Expanded(
                                        child: Text(
                                          label,
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 16,
                                          ),
                                        ),
                                      ),
                                      const Icon(
                                        Icons.edit_outlined,
                                        color: Color(0xFFB3B3B3),
                                        size: 18,
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
          ),
          if (_status.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Text(
                _status,
                style: const TextStyle(
                  color: Color(0xFF10B981),
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: SafeArea(
              top: false,
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: !_loaded || _saving ? null : _addItem,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        backgroundColor: const Color(0xFF292929),
                        side: const BorderSide(color: Color(0xFF3D3D3D)),
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                      child: const Text(
                        'Add Item',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ElevatedButton(
                      onPressed: _saving || _loading || !_loaded
                          ? null
                          : _saveWithPrompt,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF0078D4),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                      child: const Text(
                        'Save',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class MessNoticePage extends StatefulWidget {
  const MessNoticePage({
    super.key,
    required this.netId,
    required this.hostelId,
  });
  final String netId;
  final String hostelId;

  @override
  State<MessNoticePage> createState() => _MessNoticePageState();
}

class _MessNoticePageState extends State<MessNoticePage> {
  final _titleCtrl = TextEditingController();
  final _msgCtrl = TextEditingController();
  DateTime? _endTime;
  String _status = '';
  bool _sending = false;
  Map<String, dynamic>? _currentNotice;
  Uint8List? _imageBytes;
  String _imageExt = 'jpg';
  final _picker = ImagePicker();

  Future<void> _pickImage(ImageSource source) async {
    try {
      final picked = await _picker.pickImage(
        source: source,
        maxWidth: 1600,
        maxHeight: 1600,
        imageQuality: 80,
      );
      if (picked == null || !mounted) return;
      final bytes = await picked.readAsBytes();
      final lower = picked.name.toLowerCase();
      final ext = lower.endsWith('.png')
          ? 'png'
          : (lower.endsWith('.webp') ? 'webp' : 'jpg');
      setState(() {
        _imageBytes = bytes;
        _imageExt = ext;
        _status = 'Photo attached (${(bytes.length / 1024).round()} KB)';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _status = 'Could not pick photo: $e');
    }
  }

  @override
  void initState() {
    super.initState();
    _loadCurrentNotice();
  }

  Future<void> _loadCurrentNotice() async {
    final data = await _snapshots.read('notices');
    if (!mounted) return;
    final list = data['notices'];
    setState(
      () => _currentNotice = list is List ? _activeNotice(list) : null,
    );
  }

  void _editCurrentNotice() {
    final n = _currentNotice;
    if (n == null) return;
    final title = (n['title'] ?? '').toString();
    _titleCtrl.text = title.toLowerCase() == 'notice' ? '' : title;
    _msgCtrl.text = (n['message'] ?? '').toString();
    final expRaw = (n['expires_at'] ?? '').toString().trim();
    setState(() {
      _endTime = expRaw.isNotEmpty ? DateTime.tryParse(expRaw)?.toLocal() : null;
      _status = 'Loaded current notice for editing';
    });
  }

  Future<void> _deleteCurrentNotice() async {
    setState(() {
      _sending = true;
      _status = 'Removing notice...';
    });
    // Try DELETE endpoint first; fall back to expiring immediately via POST
    // so deletion works even before redeploying the Lambda binary.
    var res = await _httpJson(
      '$kApiBase/admin/notice',
      method: 'DELETE',
      body: {'hostel_id': widget.hostelId},
    );
    if (res['_status'] != 200) {
      res = await _httpJson(
        '$kApiBase/admin/notice',
        method: 'POST',
        body: {
          'hostel_id': widget.hostelId,
          'title': 'Notice',
          'message': '',
          'priority': 'normal',
          'created_by': widget.netId,
          'expires_at': DateTime.now()
              .subtract(const Duration(seconds: 5))
              .toUtc()
              .toIso8601String(),
        },
      );
    }
    if (!mounted) return;
    setState(() {
      _sending = false;
      if (res['_status'] == 200) {
        _currentNotice = null;
        _status = 'Notice removed from board';
      } else {
        _status = 'Error: ${res['error'] ?? res}';
      }
    });
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _msgCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickEndTime() async {
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: _endTime ?? now,
      firstDate: now,
      lastDate: now.add(const Duration(days: 365)),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: _endTime != null
          ? TimeOfDay.fromDateTime(_endTime!)
          : TimeOfDay.fromDateTime(now.add(const Duration(hours: 2))),
    );
    if (time == null || !mounted) return;
    setState(() {
      _endTime = DateTime(date.year, date.month, date.day, time.hour, time.minute);
    });
  }

  String _fmtEnd(DateTime dt) {
    final h12 = dt.hour % 12 == 0 ? 12 : dt.hour % 12;
    final ampm = dt.hour >= 12 ? 'PM' : 'AM';
    final mm = dt.minute.toString().padLeft(2, '0');
    return '${dt.day}/${dt.month}/${dt.year}  $h12:$mm $ampm';
  }

  Future<void> _send() async {
    final msg = _msgCtrl.text.trim();
    if (msg.isEmpty && _imageBytes == null) {
      setState(() => _status = 'Write a notice or attach a photo first');
      return;
    }
    setState(() {
      _sending = true;
      _status = _imageBytes != null ? 'Uploading photo notice...' : 'Posting notice...';
    });
    final title = _titleCtrl.text.trim().isEmpty ? 'Notice' : _titleCtrl.text.trim();
    final res = await _httpJson(
      '$kApiBase/admin/notice',
      method: 'POST',
      body: {
        'hostel_id': widget.hostelId,
        'title': title,
        'message': msg,
        'priority': 'normal',
        'created_by': widget.netId,
        if (_endTime != null) 'expires_at': _endTime!.toUtc().toIso8601String(),
        if (_imageBytes != null) 'image_base64': base64Encode(_imageBytes!),
        if (_imageBytes != null) 'image_ext': _imageExt,
      },
    );
    if (!mounted) return;
    setState(() {
      _sending = false;
      if (res['_status'] == 200) {
        _status = 'Notice posted (replaces previous notice)';
        _currentNotice = {
          'title': title,
          'message': msg,
          if (res['image_url'] != null) 'image_url': res['image_url'],
          if (_endTime != null) 'expires_at': _endTime!.toUtc().toIso8601String(),
        };
        _titleCtrl.clear();
        _msgCtrl.clear();
        _endTime = null;
        _imageBytes = null;
      } else {
        _status = 'Error: ${res['error'] ?? res}';
      }
    });
  }

  InputDecoration _fieldDec(String hint) => InputDecoration(
    hintText: hint,
    hintStyle: const TextStyle(color: _Spectrum.textMuted),
    filled: false,
    border: InputBorder.none,
    enabledBorder: InputBorder.none,
    focusedBorder: InputBorder.none,
    contentPadding: EdgeInsets.zero,
  );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _Spectrum.bg,
      appBar: AppBar(
        backgroundColor: _Spectrum.surface,
        foregroundColor: _Spectrum.textPrimary,
        elevation: 0,
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1, color: _Spectrum.border),
        ),
        title: const Text(
          'Notice Board',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          // Notice sheet composer matching Mess Admin dark theme
          Container(
            constraints: const BoxConstraints(minHeight: 280),
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: _Spectrum.surface,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: _Spectrum.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: _titleCtrl,
                  cursorColor: _Spectrum.blue,
                  style: const TextStyle(
                    color: _Spectrum.textPrimary,
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                  decoration: _fieldDec('Heading (optional)'),
                ),
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 10),
                  child: Divider(height: 1, color: _Spectrum.border),
                ),
                TextField(
                  controller: _msgCtrl,
                  cursorColor: _Spectrum.blue,
                  maxLines: 10,
                  minLines: 7,
                  style: const TextStyle(
                    color: _Spectrum.textPrimary,
                    fontSize: 15,
                    height: 1.5,
                  ),
                  decoration: _fieldDec('Type the notice for students...'),
                ),
                if (_imageBytes != null) ...[
                  const SizedBox(height: 12),
                  Stack(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Image.memory(
                          _imageBytes!,
                          width: double.infinity,
                          fit: BoxFit.fitWidth,
                        ),
                      ),
                      Positioned(
                        top: 8,
                        right: 8,
                        child: IconButton.filled(
                          onPressed: () => setState(() => _imageBytes = null),
                          style: IconButton.styleFrom(
                            backgroundColor: const Color(0xCC000000),
                            foregroundColor: Colors.white,
                          ),
                          icon: const Icon(Icons.close, size: 18),
                        ),
                      ),
                    ],
                  ),
                ],
                const Padding(
                  padding: EdgeInsets.only(top: 12),
                  child: Divider(height: 1, color: _Spectrum.border),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    TextButton.icon(
                      onPressed: _sending ? null : () => _pickImage(ImageSource.camera),
                      icon: const Icon(Icons.camera_alt_outlined, size: 18),
                      label: const Text('Take Photo'),
                    ),
                    const SizedBox(width: 8),
                    TextButton.icon(
                      onPressed: _sending ? null : () => _pickImage(ImageSource.gallery),
                      icon: const Icon(Icons.photo_library_outlined, size: 18),
                      label: const Text('Gallery'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          // Optional End Time picker
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: _Spectrum.surface,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: _Spectrum.border),
            ),
            child: Row(
              children: [
                const Icon(Icons.schedule, size: 18, color: _Spectrum.textSecondary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    _endTime == null
                        ? 'End time: Until next notice'
                        : 'Ends: ${_fmtEnd(_endTime!)}',
                    style: const TextStyle(
                      color: _Spectrum.textPrimary,
                      fontSize: 13,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: _pickEndTime,
                  child: Text(_endTime == null ? 'Set' : 'Change'),
                ),
                if (_endTime != null)
                  IconButton(
                    tooltip: 'Clear end time',
                    onPressed: () => setState(() => _endTime = null),
                    icon: const Icon(Icons.close, size: 18),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          ElevatedButton.icon(
            onPressed: _sending ? null : _send,
            icon: const Icon(Icons.push_pin_outlined, size: 18),
            label: Text(_sending ? 'Posting...' : 'Pin Notice'),
            style: ElevatedButton.styleFrom(
              backgroundColor: _Spectrum.blue,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
          ),
          if (_status.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text(
              _status,
              style: const TextStyle(
                color: _Spectrum.green,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          if (_currentNotice != null) ...[
            const SizedBox(height: 24),
            const Text(
              'Current Notice on Board',
              style: TextStyle(
                color: _Spectrum.textSecondary,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: _Spectrum.surface,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: _Spectrum.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (((_currentNotice!['title'] ?? '').toString().trim()).isNotEmpty &&
                      (_currentNotice!['title'] ?? '').toString().trim().toLowerCase() != 'notice') ...[
                    Text(
                      (_currentNotice!['title'] ?? '').toString(),
                      style: const TextStyle(
                        color: _Spectrum.textPrimary,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 6),
                  ],
                  if (((_currentNotice!['image_url'] ?? '').toString().trim()).isNotEmpty) ...[
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: Image.network(
                        _currentNotice!['image_url'].toString(),
                        width: double.infinity,
                        fit: BoxFit.fitWidth,
                        loadingBuilder: (context, child, progress) {
                          if (progress == null) return child;
                          return const Padding(
                            padding: EdgeInsets.symmetric(vertical: 20),
                            child: Center(child: CircularProgressIndicator()),
                          );
                        },
                        errorBuilder: (_, _, _) => const Text(
                          'Could not load photo preview',
                          style: TextStyle(color: _Spectrum.textMuted, fontSize: 12),
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                  ],
                  if ((_currentNotice!['message'] ?? '').toString().trim().isNotEmpty)
                    Text(
                      (_currentNotice!['message'] ?? '').toString(),
                      style: const TextStyle(
                        color: _Spectrum.textPrimary,
                        fontSize: 14,
                        height: 1.45,
                      ),
                    ),
                  if ((_currentNotice!['expires_at'] ?? '').toString().trim().isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Builder(
                      builder: (_) {
                        final exp = DateTime.tryParse(
                          (_currentNotice!['expires_at'] ?? '').toString(),
                        )?.toLocal();
                        if (exp == null) return const SizedBox.shrink();
                        return Text(
                          'Ends: ${_fmtEnd(exp)}',
                          style: const TextStyle(
                            color: _Spectrum.textMuted,
                            fontSize: 12,
                          ),
                        );
                      },
                    ),
                  ],
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton.icon(
                        onPressed: _sending ? null : _editCurrentNotice,
                        icon: const Icon(Icons.edit_outlined, size: 16),
                        label: const Text('Edit'),
                      ),
                      const SizedBox(width: 8),
                      TextButton.icon(
                        onPressed: _sending ? null : _deleteCurrentNotice,
                        style: TextButton.styleFrom(
                          foregroundColor: const Color(0xFFEF4444),
                        ),
                        icon: const Icon(Icons.delete_outline, size: 16),
                        label: const Text('Delete'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class MessCounterServicePage extends StatefulWidget {
  const MessCounterServicePage({
    super.key,
    required this.netId,
    required this.hostelId,
  });
  final String netId;
  final String hostelId;

  @override
  State<MessCounterServicePage> createState() => _MessCounterServicePageState();
}

class _MessCounterServicePageState extends State<MessCounterServicePage>
    with ForegroundSync<MessCounterServicePage> {
  String _meal = _currentMealByTime();
  final _itemCtrl = TextEditingController();
  String _counterId = '';
  bool _isOpen = false;
  bool _busy = false;
  String _summary = '';
  bool _ready = false;
  bool _failed = false;
  Map<String, dynamic>? _closeStats;

  @override
  void initState() {
    super.initState();
    watch(_snapshots.counter, _applyStatus);
    _loadStatus();
    repeat(6, _loadStatus);
  }

  @override
  void dispose() {
    _itemCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadStatus() async {
    if (_busy) return;
    await _snapshots.read('meal_status');
  }

  void _applyStatus(Json? res) {
    if (_busy) return;
    if (res == null || !validCounter(res, widget.hostelId)) {
      setState(() {
        _ready = false;
        _failed = res != null;
      });
      return;
    }
    final open = res['status'] == 'open';
    setState(() {
      _failed = false;
      _ready = true;
      if (open != _isOpen || res['counter_id'] != _counterId) {
        _itemCtrl.clear();
        _closeStats = null;
        _summary = '';
      }
      _isOpen = open;
      _counterId = (res['counter_id'] ?? '').toString();
      final meal = (res['meal'] ?? '').toString().toLowerCase();
      if (open && ['breakfast', 'lunch', 'snacks', 'dinner'].contains(meal)) {
        _meal = meal;
      }
    });
  }

  Future<void> _toggleCounter(bool turnOn) async {
    if (_busy || !_ready) return;
    final store = _snapshots;
    final hostel = widget.hostelId;
    final meal = _meal;
    setState(() {
      _busy = true;
      _summary = '';
    });
    final res = await _httpJson(
      '$kApiBase/admin/counter/${turnOn ? 'start' : 'close'}',
      method: 'POST',
      body: {
        'hostel_id': hostel,
        if (turnOn) ...{
          'meal': meal,
          if (_itemCtrl.text.trim().isNotEmpty) 'item': _itemCtrl.text.trim(),
          'started_by': widget.netId,
        } else ...{
          'counter_id': _counterId,
          'closed_by': widget.netId,
        },
      },
    );
    final ok = res['_status'] == 200 && res['ok'] == true;
    if (ok) {
      store.acknowledgeCounter(res, hostel, meal, turnOn);
    } else {
      store.acceptEvent(res['counter'], hostel);
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
    });
    _applyStatus(store.counter.value);
    if (!ok) {
      setState(() {
        _summary =
            res['error']?.toString() ??
            'Could not confirm change. Checking counter…';
      });
      pushed(_loadStatus);
    } else if (_counterId == res['counter_id'] && _isOpen == turnOn) {
      setState(() {
        _closeStats = turnOn ? null : res;
        _summary = turnOn
            ? 'Counter opened for ${meal.toUpperCase()}'
            : 'Counter closed · Excel report saved';
      });
    }
  }

  Widget _statBox(String label, String value, Color color) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: _Spectrum.surface,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: _Spectrum.border),
        ),
        child: Column(
          children: [
            Text(
              value,
              style: TextStyle(
                color: color,
                fontSize: 22,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              style: const TextStyle(
                color: _Spectrum.textSecondary,
                fontSize: 11,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _Spectrum.bg,
      appBar: AppBar(
        backgroundColor: _Spectrum.surface,
        foregroundColor: _Spectrum.textPrimary,
        elevation: 0,
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1, color: _Spectrum.border),
        ),
        title: const Text(
          'Counter Service',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
        ),
        actions: [
          IconButton(
            onPressed: _loadStatus,
            icon: const Icon(Icons.refresh, size: 20),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          if (!_ready) ...[
            const LinearProgressIndicator(),
            const SizedBox(height: 16),
            Text(
              _failed
                  ? 'Counter unavailable. Reconnecting…'
                  : 'Checking counter…',
              style: const TextStyle(color: Colors.white),
            ),
          ] else ...[
            // Status Hero Card
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: _Spectrum.surface,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: _isOpen ? _Spectrum.green : _Spectrum.border,
                ),
              ),
              child: SwitchListTile(
                contentPadding: EdgeInsets.zero,
                activeThumbColor: _Spectrum.green,
                title: Text(
                  !_ready
                      ? 'Checking counter…'
                      : _isOpen
                      ? 'SERVING NOW'
                      : 'COUNTER CLOSED',
                  style: TextStyle(
                    color: _isOpen ? _Spectrum.green : _Spectrum.textPrimary,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.6,
                  ),
                ),
                subtitle: Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    _counterId.isEmpty ? 'No active session' : _counterId,
                    style: const TextStyle(
                      color: _Spectrum.textSecondary,
                      fontSize: 12,
                    ),
                  ),
                ),
                value: _isOpen,
                onChanged: _busy || !_ready ? null : _toggleCounter,
              ),
            ),
            const SizedBox(height: 18),
            DropdownButtonFormField<String>(
              key: ValueKey((_counterId, _isOpen)),
              initialValue: _meal,
              dropdownColor: _Spectrum.surfaceAlt,
              style: const TextStyle(color: _Spectrum.textPrimary),
              decoration: InputDecoration(
                labelText: 'Meal',
                labelStyle: const TextStyle(color: _Spectrum.textSecondary),
                filled: true,
                fillColor: _Spectrum.surface,
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(6),
                  borderSide: const BorderSide(color: _Spectrum.border),
                ),
                disabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(6),
                  borderSide: const BorderSide(color: _Spectrum.border),
                ),
              ),
              items: ['breakfast', 'lunch', 'snacks', 'dinner']
                  .map(
                    (m) => DropdownMenuItem(
                      value: m,
                      child: Text(m[0].toUpperCase() + m.substring(1)),
                    ),
                  )
                  .toList(),
              onChanged: _busy || _isOpen
                  ? null
                  : (v) => setState(() => _meal = v ?? _meal),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _itemCtrl,
              enabled: !_busy && !_isOpen,
              style: const TextStyle(color: _Spectrum.textPrimary),
              decoration: InputDecoration(
                labelText: 'Item / Counter Note (optional)',
                labelStyle: const TextStyle(color: _Spectrum.textSecondary),
                filled: true,
                fillColor: _Spectrum.surface,
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(6),
                  borderSide: const BorderSide(color: _Spectrum.border),
                ),
                disabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(6),
                  borderSide: const BorderSide(color: _Spectrum.border),
                ),
              ),
            ),
          ],
          if (_busy) ...[
            const SizedBox(height: 18),
            const Center(
              child: CircularProgressIndicator(color: _Spectrum.blue),
            ),
          ],
          if (_summary.isNotEmpty) ...[
            const SizedBox(height: 18),
            Text(
              _summary,
              style: const TextStyle(
                color: _Spectrum.green,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          if (_closeStats != null) ...[
            const SizedBox(height: 14),
            Row(
              children: [
                _statBox(
                  'TOTAL',
                  '${_closeStats!['total_scanned'] ?? 0}',
                  _Spectrum.blue,
                ),
                const SizedBox(width: 8),
                _statBox('VEG', '${_closeStats!['veg'] ?? 0}', _Spectrum.green),
                const SizedBox(width: 8),
                _statBox(
                  'NON-VEG',
                  '${_closeStats!['nonveg'] ?? 0}',
                  _Spectrum.orange,
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _ItemEditorDialog extends StatefulWidget {
  const _ItemEditorDialog({
    required this.title,
    required this.initialText,
    required this.confirmLabel,
    required this.allowDelete,
  });

  final String title;
  final String initialText;
  final String confirmLabel;
  final bool allowDelete;

  @override
  State<_ItemEditorDialog> createState() => _ItemEditorDialogState();
}

class _ItemEditorDialogState extends State<_ItemEditorDialog> {
  late final TextEditingController _ctrl;
  late String _diet;

  @override
  void initState() {
    super.initState();
    final (label, diet) = _parseDiet(widget.initialText);
    _ctrl = TextEditingController(text: label);
    _diet = diet;
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Widget _dietChoice(String value, String label, Color color) {
    final selected = _diet == value;
    return Expanded(
      child: InkWell(
        onTap: () => setState(() => _diet = value),
        borderRadius: BorderRadius.circular(6),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 11),
          decoration: BoxDecoration(
            color: selected ? color : const Color(0xFF1F1F1F),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(
              color: selected ? color : const Color(0xFF3D3D3D),
              width: 1.2,
            ),
          ),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: const Color(0xFF292929),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: const BorderSide(color: Color(0xFF3D3D3D)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              widget.title,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _ctrl,
              autofocus: true,
              style: const TextStyle(color: Colors.white, fontSize: 15),
              decoration: InputDecoration(
                labelText: 'Item name',
                labelStyle: const TextStyle(color: Color(0xFFB3B3B3)),
                filled: true,
                fillColor: const Color(0xFF1F1F1F),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(6),
                  borderSide: const BorderSide(color: Color(0xFF3D3D3D)),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(6),
                  borderSide: const BorderSide(
                    color: Color(0xFF0078D4),
                    width: 1.5,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                _dietChoice('veg', 'Veg', const Color(0xFF16A34A)),
                const SizedBox(width: 8),
                _dietChoice('egg', 'Egg', const Color(0xFFCA8A04)),
                const SizedBox(width: 8),
                _dietChoice('nonveg', 'Non-Veg', const Color(0xFFEA580C)),
              ],
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                if (widget.allowDelete) ...[
                  TextButton(
                    onPressed: () =>
                        Navigator.pop(context, {'action': 'delete'}),
                    child: const Text(
                      'Delete',
                      style: TextStyle(
                        color: Color(0xFFEF4444),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
                const Spacer(),
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text(
                    'Cancel',
                    style: TextStyle(color: Color(0xFFD6D6D6)),
                  ),
                ),
                const SizedBox(width: 8),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF0078D4),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 12,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(6),
                    ),
                  ),
                  onPressed: () => Navigator.pop(context, {
                    'action': 'save',
                    'text': _encodeDiet(_ctrl.text, _diet),
                  }),
                  child: Text(
                    widget.confirmLabel,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 4. Super Admin Portal
// ---------------------------------------------------------------------------
class SuperAdminPortal extends StatelessWidget {
  const SuperAdminPortal({
    super.key,
    required this.netId,
    required this.hostelId,
  });
  final String netId;
  final String hostelId;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('Super Admin · $netId'),
        actions: [
          IconButton(
            onPressed: () => _logout(context),
            icon: const Icon(Icons.logout),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Padding(
            padding: EdgeInsets.only(left: 4, bottom: 8),
            child: Text(
              'PORTALS',
              style: TextStyle(
                color: Color(0xFF9A9A9E),
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.0,
              ),
            ),
          ),
          Card(
            child: ListTile(
              leading: const Icon(
                Icons.admin_panel_settings,
                color: Color(0xFF0078D4),
              ),
              title: const Text('Mess Admin Portal'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) =>
                      MessAdminPortal(netId: netId, hostelId: hostelId),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Card(
            child: ListTile(
              leading: const Icon(
                Icons.qr_code_scanner,
                color: Color(0xFF16A34A),
              ),
              title: const Text('Counter Scanner Portal'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) =>
                      CounterPortal(netId: netId, hostelId: hostelId),
                ),
              ),
            ),
          ),
          const SizedBox(height: 20),
          const Padding(
            padding: EdgeInsets.only(left: 4, bottom: 8),
            child: Text(
              'REPORTS',
              style: TextStyle(
                color: Color(0xFF9A9A9E),
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.0,
              ),
            ),
          ),
          Card(
            child: ListTile(
              leading: const Icon(
                Icons.calendar_month,
                color: Color(0xFF0078D4),
              ),
              title: const Text('Meal Reports (Calendar)'),
              subtitle: const Text('Filter by date & meal, view or download'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const SuperAdminReportPage()),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Notices Page (Dedicated screen with internal "New notice available" bubble)
// ---------------------------------------------------------------------------
class NoticesPage extends StatefulWidget {
  const NoticesPage({
    super.key,
    required this.notices,
    required this.hasNewNotice,
    required this.onRefresh,
  });

  final List<dynamic> notices;
  final bool hasNewNotice;
  final Future<List<dynamic>> Function() onRefresh;

  @override
  State<NoticesPage> createState() => _NoticesPageState();
}

class _NoticesPageState extends State<NoticesPage>
    with ForegroundSync<NoticesPage> {
  late List<dynamic> _notices;
  late bool _showNewBubble;

  @override
  void initState() {
    super.initState();
    repeat(20, _handleRefresh);
    _notices = widget.notices;
    _handleRefresh();
    _showNewBubble = widget.hasNewNotice && widget.notices.isNotEmpty;
    watch(_snapshots.notices, (data) {
      final list = data?['notices'];
      setState(() {
        if (list is List) _notices = list;
      });
    });
  }

  Future<void> _handleRefresh() async {
    final prevId = _notices.isNotEmpty
        ? (_notices.first as Map<String, dynamic>)['id']?.toString()
        : null;
    final updated = await widget.onRefresh();
    if (!mounted) return;
    final newId = updated.isNotEmpty
        ? (updated.first as Map<String, dynamic>)['id']?.toString()
        : null;
    setState(() {
      _notices = updated;
      if (newId != null && newId != prevId) {
        _showNewBubble = true;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDark = _isDarkTheme(context);
    final bgColor = isDark ? const Color(0xFF161618) : const Color(0xFFF0F2F5);
    final barColor = isDark ? const Color(0xFF1A1A1C) : const Color(0xFFE9EEF5);
    final fgColor = isDark ? const Color(0xFFF5F5F7) : const Color(0xFF0F172A);
    final divColor = isDark ? const Color(0xFF2E2E32) : const Color(0xFFD1D8E2);
    return Scaffold(
      backgroundColor: bgColor,
      appBar: AppBar(
        backgroundColor: barColor,
        foregroundColor: fgColor,
        elevation: 0,
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Divider(height: 1, thickness: 1, color: divColor),
        ),
        title: const Text(
          'Notices',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
        ),
        actions: [
          IconButton(
            onPressed: _handleRefresh,
            icon: Icon(Icons.refresh, color: fgColor),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _handleRefresh,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (_showNewBubble && _activeNotice(_notices) != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
                child: Row(
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: const BoxDecoration(
                        color: Color(0xFF0078D4),
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'New notice available',
                        style: TextStyle(
                          color: fgColor,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    GestureDetector(
                      onTap: () => setState(() => _showNewBubble = false),
                      child: Icon(
                        Icons.close,
                        color: isDark
                            ? const Color(0xFFD1D5DB)
                            : const Color(0xFF374151),
                        size: 16,
                      ),
                    ),
                  ],
                ),
              ),
            if (_notices.isEmpty && _snapshots.notices.value == null)
              const LinearProgressIndicator()
            else if (_notices.isEmpty &&
                _snapshots.notices.value?['_status'] != 200)
              const Text('Notice board unavailable. Reconnecting…')
            else
              Builder(
                builder: (context) {
                  // Only show the single latest active notice (no history list).
                  final active = _activeNotice(_notices);
                  if (active == null) {
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 64),
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          const emptyRatio = 679.0 / 436.0;
                          final w = constraints.maxWidth.clamp(240.0, 360.0);
                          final h = w / emptyRatio;
                          return Center(
                            child: SizedBox(
                              width: w,
                              height: h,
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  Positioned(
                                    left: w * 0.06,
                                    top: h * 0.15,
                                    right: w * 0.06,
                                    bottom: h * 0.08,
                                    child: Center(
                                      child: Text(
                                        'No notice available',
                                        textAlign: TextAlign.center,
                                        style: GoogleFonts.patrickHand(
                                          color: isDark
                                              ? const Color(0xFFD1D5DB)
                                              : const Color(0xFF475569),
                                          fontSize: 22,
                                          letterSpacing: 0.3,
                                        ),
                                      ),
                                    ),
                                  ),
                                  IgnorePointer(
                                    child: Image.asset(
                                      'assets/notice_empty_${isDark ? 'dark' : 'light'}.png',
                                      fit: BoxFit.fill,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    );
                  }
                  final title = (active['title'] ?? '').toString().trim();
                  final message = (active['message'] ?? '').toString().trim();
                  final imageUrl = (active['image_url'] ?? '').toString().trim();
                  final showTitle =
                      title.isNotEmpty && title.toLowerCase() != 'notice';
                  // Illustrated chalk & borderless photo directly on canvas (zero box effect)
                  return Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 8,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (showTitle) ...[
                          Text(
                            title,
                            style: GoogleFonts.patrickHand(
                              color: fgColor,
                              fontSize: 26,
                              fontWeight: FontWeight.w700,
                              height: 1.2,
                              letterSpacing: 0.3,
                            ),
                          ),
                          const SizedBox(height: 12),
                        ],
                        if (imageUrl.isNotEmpty) ...[
                          GestureDetector(
                            onTap: () =>
                                _openZoomedNoticeImage(context, imageUrl),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              child: Image.network(
                                imageUrl,
                                width: double.infinity,
                                fit: BoxFit.fitWidth,
                                loadingBuilder: (context, child, progress) {
                                  if (progress == null) return child;
                                  return const Padding(
                                    padding: EdgeInsets.symmetric(vertical: 40),
                                    child: Center(
                                      child: CircularProgressIndicator(),
                                    ),
                                  );
                                },
                                errorBuilder: (_, _, _) => const Padding(
                                  padding: EdgeInsets.symmetric(vertical: 24),
                                  child: Text(
                                    'Could not load notice photo. Pull to refresh.',
                                    style: TextStyle(fontSize: 13),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Tap photo to zoom',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: isDark
                                  ? const Color(0xFF9CA3AF)
                                  : const Color(0xFF64748B),
                              fontSize: 11.5,
                            ),
                          ),
                          if (message.isNotEmpty) const SizedBox(height: 18),
                        ],
                        if (message.isNotEmpty)
                          Text(
                            message,
                            style: GoogleFonts.patrickHand(
                              color: isDark
                                  ? const Color(0xFFE5E7EB)
                                  : const Color(0xFF1E293B),
                              fontSize: 21,
                              height: 1.45,
                              letterSpacing: 0.25,
                            ),
                          ),
                      ],
                    ),
                  );
                },
              ),
          ],
        ),
      ),
    );
  }
}

class SuperAdminReportPage extends StatefulWidget {
  const SuperAdminReportPage({super.key});

  @override
  State<SuperAdminReportPage> createState() => _SuperAdminReportPageState();
}

class _SuperAdminReportPageState extends State<SuperAdminReportPage>
    with ForegroundSync<SuperAdminReportPage> {
  DateTime _selectedDate = DateTime.now();
  List<Map<String, dynamic>> _files = [];
  bool _loading = false;
  String _result = '';

  @override
  void initState() {
    super.initState();
    _loadReportsForMonth(_selectedDate);
    repeat(25, () {
      if (!_loading && ModalRoute.of(context)?.isCurrent == true) {
        _loadReportsForMonth(_selectedDate, silent: true);
      }
    });
  }

  int _requestId = 0;
  String? _loadedMonth;
  bool _reportsFailed = false;
  Future<void> _loadReportsForMonth(DateTime dt, {bool silent = false}) async {
    final id = ++_requestId;
    final prefix =
        '${dt.year.toString().padLeft(4, '0')}/${dt.month.toString().padLeft(2, '0')}/';
    if (!silent) {
      setState(() {
        final previous = _snapshots.reports[prefix];
        if (previous != null &&
            previous.any(
              (f) => f['key'].toString().contains(
                dt.toIso8601String().substring(0, 10),
              ),
            )) {
          _files = previous;
          _loadedMonth = prefix;
        }
        _loading = _loadedMonth != prefix || _files.isEmpty;
        _reportsFailed = false;
        _result = '';
      });
    }
    final res = await _httpJson(
      '$kApiBase/admin/reports/list?prefix=${Uri.encodeQueryComponent(prefix)}',
    );
    if (!mounted || id != _requestId || (silent && res['_status'] != 200)) {
      return;
    }
    setState(() {
      _loading = false;
      if (res['_status'] == 200 && res['files'] is List) {
        _loadedMonth = prefix;
        if (_result.startsWith('Unable to refresh reports')) _result = '';
        _reportsFailed = false;
        _files = (res['files'] as List)
            .whereType<Map<String, dynamic>>()
            .toList()
            .reversed
            .toList();
        _snapshots.reports[prefix] = _files;
      } else {
        _reportsFailed = _loadedMonth != prefix;
        if (_reportsFailed) _files = [];
        _result = 'Unable to refresh reports. Retrying automatically…';
      }
    });
  }

  Future<void> _openInAppViewer(String key) async {
    setState(() => _result = 'Opening report...');
    final res = await _httpJson(
      '$kApiBase/admin/counter/report?key=${Uri.encodeQueryComponent(key)}',
    );
    if (!mounted) return;
    final url = res['download_url']?.toString();
    if (res['_status'] != 200 || url == null || url.isEmpty) {
      setState(() => _result = 'Could not load report: ${res['error'] ?? res}');
      return;
    }
    try {
      final req = await _sharedHttpClient.getUrl(Uri.parse(url));
      final resp = await req.close();
      final bytes = await resp.fold<List<int>>([], (a, b) => a..addAll(b));
      if (!mounted) return;
      final workbook = await compute(decodeReport, bytes);
      if (!mounted) return;
      setState(() => _result = '');
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => _InAppExcelViewerPage(
            title: key.split('/').last,
            workbook: workbook,
          ),
        ),
      );
    } catch (e) {
      if (mounted) setState(() => _result = 'Error opening report: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final dateStr =
        '${_selectedDate.year.toString().padLeft(4, '0')}-${_selectedDate.month.toString().padLeft(2, '0')}-${_selectedDate.day.toString().padLeft(2, '0')}';
    final dayFiles = _files
        .where((f) => (f['key'] ?? '').toString().contains(dateStr))
        .toList();

    return Scaffold(
      backgroundColor: const Color(0xFF1F1F1F),
      appBar: AppBar(
        backgroundColor: const Color(0xFF242424),
        foregroundColor: Colors.white,
        title: const Text('Meal Reports (Calendar)'),
        actions: [
          IconButton(
            onPressed: () => _loadReportsForMonth(_selectedDate),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: CalendarDatePicker(
              initialDate: _selectedDate,
              firstDate: DateTime(2025, 1, 1),
              lastDate: DateTime(2030, 12, 31),
              onDateChanged: (dt) {
                final monthChanged =
                    dt.year != _selectedDate.year ||
                    dt.month != _selectedDate.month;
                setState(() => _selectedDate = dt);
                if (monthChanged) _loadReportsForMonth(dt);
              },
            ),
          ),
          const SizedBox(height: 16),
          Text(
            _loading || _reportsFailed
                ? 'Reports for $dateStr'
                : 'Reports for $dateStr (${dayFiles.length})',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 16,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          if (_loading)
            const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: CircularProgressIndicator(),
              ),
            )
          else if (_reportsFailed)
            const SizedBox.shrink()
          else if (dayFiles.isEmpty)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(20),
                child: Text('No Excel reports saved for this date.'),
              ),
            )
          else
            for (final f in dayFiles)
              Card(
                child: ListTile(
                  leading: const Icon(
                    Icons.table_chart,
                    color: Color(0xFF16A34A),
                  ),
                  title: Text(
                    (f['key'] ?? '').toString().split('/').last,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text('${f['size'] ?? 0} bytes  ·  Tap to view'),
                  trailing: const Icon(
                    Icons.chevron_right,
                    color: Color(0xFF0078D4),
                  ),
                  onTap: () => _openInAppViewer((f['key'] ?? '').toString()),
                ),
              ),
          if (_result.isNotEmpty) ...[
            const SizedBox(height: 14),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: SelectableText(_result),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

String _formatFullDayDate(DateTime dt) {
  const days = [
    'Monday', 'Tuesday', 'Wednesday', 'Thursday',
    'Friday', 'Saturday', 'Sunday',
  ];
  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  return '${days[dt.weekday - 1]}, ${dt.day.toString().padLeft(2, '0')} ${months[dt.month - 1]} ${dt.year}';
}

String _formatTime12(DateTime dt) {
  final h12 = dt.hour % 12 == 0 ? 12 : dt.hour % 12;
  final ampm = dt.hour >= 12 ? 'PM' : 'AM';
  return '${h12.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')} $ampm';
}

const List<String> kDefaultTestHostels = [
  'Normal',
  'Premium',
  'Deluxe',
  'Executive',
];

String _normalizeMealStatus(String raw) {
  final key = raw.trim().toLowerCase().replaceAll(RegExp(r'[-_ ]'), '');
  if (key == 'veg') return 'veg';
  if (key == 'nonveg') return 'nonveg';
  return 'unverified';
}

String _statusDisplayLabel(String statusKey) {
  switch (statusKey) {
    case 'veg':
      return 'VEG';
    case 'nonveg':
      return 'NON-VEG';
    default:
      return 'NOT VERIFIED';
  }
}

DateTime? _parseReportDateTime(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty || trimmed == '—' || trimmed == '-') return null;
  final iso = DateTime.tryParse(trimmed)?.toLocal();
  if (iso != null) return iso;
  final m = RegExp(r'^(\d{1,2}):(\d{2})(?::\d{2})?\s*(AM|PM)?$', caseSensitive: false)
      .firstMatch(trimmed);
  if (m != null) {
    var h = int.tryParse(m.group(1)!) ?? 0;
    final min = int.tryParse(m.group(2)!) ?? 0;
    final ampm = m.group(3)?.toUpperCase();
    if (ampm == 'PM' && h < 12) h += 12;
    if (ampm == 'AM' && h == 12) h = 0;
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day, h, min);
  }
  return null;
}

String _formatTimeOnly(String raw) {
  final dt = _parseReportDateTime(raw);
  if (dt == null) {
    final t = raw.trim();
    return (t.isEmpty || t == '—') ? '—' : t;
  }
  return _formatTime12(dt);
}

List<List<String>> _normalizeReportRows(List<List<String>> rows) {
  if (rows.isEmpty) return const [];
  final header = rows.first.map((e) => e.trim().toLowerCase()).toList();
  final isNewSchema = header.contains('username') && header.contains('net id');
  final result = <List<String>>[];
  for (var i = 1; i < rows.length; i++) {
    final r = rows[i];
    if (r.isEmpty || r.every((c) => c.trim().isEmpty)) continue;
    String username;
    String netId;
    String hostel;
    String statusRaw;
    String timeRaw;
    if (isNewSchema) {
      username = r.isNotEmpty ? r[0].trim() : '';
      netId = r.length > 1 ? r[1].trim() : '';
      hostel = r.length > 2 ? r[2].trim() : '';
      statusRaw = r.length > 3 ? r[3].trim() : '';
      timeRaw = r.length > 4 ? r[4].trim() : '';
    } else {
      // Legacy schema: User ID, Hostel / Mess, Meal Type, Scanned By, Scanned At / Date, Time
      netId = r.isNotEmpty ? r[0].trim() : '';
      username = netId;
      hostel = r.length > 1 ? r[1].trim() : '';
      statusRaw = r.length > 2 ? r[2].trim() : '';
      timeRaw = r.length > 5 && r[5].trim().isNotEmpty
          ? r[5].trim()
          : (r.length > 4 ? r[4].trim() : '');
    }
    if (hostel.isEmpty || hostel == kDefaultHostel) {
      hostel = kDefaultTestHostels[i % kDefaultTestHostels.length];
    }
    final statusKey = _normalizeMealStatus(statusRaw);
    final timeStr = statusKey == 'unverified' ? '—' : _formatTimeOnly(timeRaw);
    result.add([username, netId, hostel, _statusDisplayLabel(statusKey), timeStr]);
  }
  return result;
}

List<int>? encodeReport(List<List<String>> rows) {
  final out = xl.Excel.createExcel();
  final defaultName = out.getDefaultSheet()!;
  out.rename(defaultName, 'Hostel 360 Report');
  final sheet = out['Hostel 360 Report'];

  final normalized = _normalizeReportRows(rows);

  var vegCount = 0;
  var nonVegCount = 0;
  var unverifiedCount = 0;
  DateTime? firstDt;
  DateTime? lastDt;

  for (var i = 0; i < normalized.length; i++) {
    final r = normalized[i];
    final key = _normalizeMealStatus(r[3]);
    if (key == 'veg') {
      vegCount++;
    } else if (key == 'nonveg') {
      nonVegCount++;
    } else {
      unverifiedCount++;
    }
    final dt = _parseReportDateTime(r[4]);
    if (dt != null) {
      if (firstDt == null || dt.isBefore(firstDt)) firstDt = dt;
      if (lastDt == null || dt.isAfter(lastDt)) lastDt = dt;
    }
  }
  final verifiedCount = vegCount + nonVegCount;
  final dateLabel = _formatFullDayDate(firstDt ?? DateTime.now());
  final rangeLabel = (firstDt != null && lastDt != null)
      ? '${_formatTime12(firstDt)} – ${_formatTime12(lastDt)}'
      : '—';

  final thinBorder = xl.Border(
    borderStyle: xl.BorderStyle.Thin,
    borderColorHex: xl.ExcelColor.fromHexString('#CBD5E1'),
  );

  final brandStyle = xl.CellStyle(
    bold: true,
    fontSize: 18,
    fontColorHex: xl.ExcelColor.fromHexString('#FFFFFF'),
    backgroundColorHex: xl.ExcelColor.fromHexString('#1E293B'),
    horizontalAlign: xl.HorizontalAlign.Left,
    verticalAlign: xl.VerticalAlign.Center,
  );
  final brandSubStyle = xl.CellStyle(
    fontSize: 10,
    fontColorHex: xl.ExcelColor.fromHexString('#CBD5E1'),
    backgroundColorHex: xl.ExcelColor.fromHexString('#1E293B'),
    horizontalAlign: xl.HorizontalAlign.Left,
    verticalAlign: xl.VerticalAlign.Center,
  );
  final rightDateStyle = xl.CellStyle(
    bold: true,
    fontSize: 10,
    fontColorHex: xl.ExcelColor.fromHexString('#FFFFFF'),
    backgroundColorHex: xl.ExcelColor.fromHexString('#1E293B'),
    horizontalAlign: xl.HorizontalAlign.Right,
    verticalAlign: xl.VerticalAlign.Center,
  );
  final rightMetaStyle = xl.CellStyle(
    fontSize: 10,
    fontColorHex: xl.ExcelColor.fromHexString('#E2E8F0'),
    backgroundColorHex: xl.ExcelColor.fromHexString('#1E293B'),
    horizontalAlign: xl.HorizontalAlign.Right,
    verticalAlign: xl.VerticalAlign.Center,
  );
  final kpiStyle = xl.CellStyle(
    bold: true,
    fontSize: 10,
    fontColorHex: xl.ExcelColor.fromHexString('#1E293B'),
    backgroundColorHex: xl.ExcelColor.fromHexString('#E8EEF5'),
    horizontalAlign: xl.HorizontalAlign.Left,
    verticalAlign: xl.VerticalAlign.Center,
    bottomBorder: thinBorder,
  );
  final headerStyle = xl.CellStyle(
    bold: true,
    fontSize: 10,
    fontColorHex: xl.ExcelColor.fromHexString('#FFFFFF'),
    backgroundColorHex: xl.ExcelColor.fromHexString('#334155'),
    horizontalAlign: xl.HorizontalAlign.Center,
    verticalAlign: xl.VerticalAlign.Center,
    topBorder: thinBorder,
    bottomBorder: thinBorder,
    leftBorder: thinBorder,
    rightBorder: thinBorder,
  );
  final vegBadgeStyle = xl.CellStyle(
    bold: true,
    fontSize: 10,
    fontColorHex: xl.ExcelColor.fromHexString('#166534'),
    backgroundColorHex: xl.ExcelColor.fromHexString('#DCFCE7'),
    horizontalAlign: xl.HorizontalAlign.Center,
    verticalAlign: xl.VerticalAlign.Center,
    topBorder: thinBorder,
    bottomBorder: thinBorder,
    leftBorder: thinBorder,
    rightBorder: thinBorder,
  );
  final nonVegBadgeStyle = xl.CellStyle(
    bold: true,
    fontSize: 10,
    fontColorHex: xl.ExcelColor.fromHexString('#9A3412'),
    backgroundColorHex: xl.ExcelColor.fromHexString('#FFEDD5'),
    horizontalAlign: xl.HorizontalAlign.Center,
    verticalAlign: xl.VerticalAlign.Center,
    topBorder: thinBorder,
    bottomBorder: thinBorder,
    leftBorder: thinBorder,
    rightBorder: thinBorder,
  );
  final unverifiedBadgeStyle = xl.CellStyle(
    bold: true,
    fontSize: 10,
    fontColorHex: xl.ExcelColor.fromHexString('#475569'),
    backgroundColorHex: xl.ExcelColor.fromHexString('#F1F5F9'),
    horizontalAlign: xl.HorizontalAlign.Center,
    verticalAlign: xl.VerticalAlign.Center,
    topBorder: thinBorder,
    bottomBorder: thinBorder,
    leftBorder: thinBorder,
    rightBorder: thinBorder,
  );
  final rowWhiteLeft = xl.CellStyle(
    fontSize: 10,
    fontColorHex: xl.ExcelColor.fromHexString('#0F172A'),
    backgroundColorHex: xl.ExcelColor.fromHexString('#FFFFFF'),
    horizontalAlign: xl.HorizontalAlign.Left,
    verticalAlign: xl.VerticalAlign.Center,
    topBorder: thinBorder,
    bottomBorder: thinBorder,
    leftBorder: thinBorder,
    rightBorder: thinBorder,
  );
  final rowWhiteCenter = rowWhiteLeft.copyWith(
    horizontalAlignVal: xl.HorizontalAlign.Center,
  );
  final rowAltLeft = rowWhiteLeft.copyWith(
    backgroundColorHexVal: xl.ExcelColor.fromHexString('#F8FAFC'),
  );
  final rowAltCenter = rowAltLeft.copyWith(
    horizontalAlignVal: xl.HorizontalAlign.Center,
  );

  // Write dark navy banner across A-E WITHOUT calling sheet.merge()
  // (package:excel clears text/fill on merged ranges in some Excel viewers).
  sheet.setRowHeight(0, 28);
  sheet.setRowHeight(1, 20);
  sheet.setRowHeight(2, 18);
  sheet.setRowHeight(3, 24);
  sheet.setRowHeight(4, 8);
  sheet.setRowHeight(5, 24);

  void put(int c, int r, String text, xl.CellStyle style) {
    final cell = sheet.cell(
      xl.CellIndex.indexByColumnRow(columnIndex: c, rowIndex: r),
    );
    cell.value = xl.TextCellValue(text);
    cell.cellStyle = style;
  }

  // Row 0: Left HOSTEL 360 | Right Date & Day
  put(0, 0, '  HOSTEL 360', brandStyle);
  put(1, 0, '', brandStyle);
  put(2, 0, '', brandStyle);
  put(3, 0, '', rightDateStyle);
  put(4, 0, '$dateLabel  ', rightDateStyle);

  // Row 1: Left Subtitle | Right Start-End Time & Verified count
  put(0, 1, '  Meal Verification Report', brandSubStyle);
  put(1, 1, '', brandSubStyle);
  put(2, 1, '', brandSubStyle);
  put(3, 1, 'Time: $rangeLabel', rightMetaStyle);
  put(4, 1, 'Verified: $verifiedCount/${normalized.length}  ', rightMetaStyle);

  // 5-column Summary Table (Row 2 labels, Row 3 color-coded values)
  final summaryLabelStyle = kpiStyle.copyWith(
    fontSizeVal: 9,
    horizontalAlignVal: xl.HorizontalAlign.Center,
    topBorderVal: thinBorder,
    leftBorderVal: thinBorder,
    rightBorderVal: thinBorder,
    bottomBorderVal: thinBorder,
  );
  final summaryBaseVal = xl.CellStyle(
    bold: true,
    fontSize: 12,
    horizontalAlign: xl.HorizontalAlign.Center,
    verticalAlign: xl.VerticalAlign.Center,
    topBorder: thinBorder,
    bottomBorder: thinBorder,
    leftBorder: thinBorder,
    rightBorder: thinBorder,
  );
  final summaryStats = [
    ('TOTAL', '${normalized.length}', '#1E293B', '#F8FAFC'),
    ('VERIFIED', '$verifiedCount', '#0369A1', '#E0F2FE'),
    ('NOT VERIFIED', '$unverifiedCount', '#475569', '#F1F5F9'),
    ('VEG', '$vegCount', '#166534', '#DCFCE7'),
    ('NON-VEG', '$nonVegCount', '#9A3412', '#FFEDD5'),
  ];
  for (var c = 0; c < summaryStats.length; c++) {
    final (label, val, fg, bg) = summaryStats[c];
    put(c, 2, label, summaryLabelStyle);
    put(
      c,
      3,
      val,
      summaryBaseVal.copyWith(
        fontColorHexVal: xl.ExcelColor.fromHexString(fg),
        backgroundColorHexVal: xl.ExcelColor.fromHexString(bg),
      ),
    );
  }

  const headers = ['Username', 'Net ID', 'Hostel', 'Status', 'Time'];
  for (var c = 0; c < headers.length; c++) {
    put(c, 5, headers[c], headerStyle);
  }

  final maxLens = [18, 16, 16, 16, 14];
  for (var i = 0; i < normalized.length; i++) {
    final row = normalized[i];
    final r = 6 + i;
    sheet.setRowHeight(r, 20);

    final isAlt = i.isOdd;
    final leftStyle = isAlt ? rowAltLeft : rowWhiteLeft;
    final centerStyle = isAlt ? rowAltCenter : rowWhiteCenter;
    final statusKey = _normalizeMealStatus(row[3]);
    final badgeStyle = statusKey == 'veg'
        ? vegBadgeStyle
        : statusKey == 'nonveg'
        ? nonVegBadgeStyle
        : unverifiedBadgeStyle;

    put(0, r, row[0], leftStyle);
    put(1, r, row[1], leftStyle);
    put(2, r, row[2], centerStyle);
    put(3, r, row[3], badgeStyle);
    put(4, r, row[4], centerStyle);

    for (var c = 0; c < 5; c++) {
      if (row[c].length + 4 > maxLens[c]) maxLens[c] = row[c].length + 4;
    }
  }

  for (var c = 0; c < 5; c++) {
    sheet.setColumnWidth(c, maxLens[c].clamp(14, 34).toDouble());
  }

  return out.encode();
}

Map<String, List<List<String>>> decodeReport(List<int> bytes) {
  // Some Excel writers use package-absolute worksheet relationships.
  final zip = ZipDecoder().decodeBytes(bytes);
  const path = 'xl/_rels/workbook.xml.rels';
  final relationships = zip.findFile(path);
  if (relationships != null) {
    final original = utf8.decode(relationships.content as List<int>);
    final relative = original.replaceAll('Target="/xl/', 'Target="');
    if (original != relative) {
      final data = utf8.encode(relative);
      zip.addFile(ArchiveFile(path, data.length, data));
      bytes = ZipEncoder().encode(zip)!;
    }
  }
  final workbook = xl.Excel.decodeBytes(bytes);
  return workbook.tables.map((name, sheet) {
    final rows = sheet.rows;
    final start = rows.indexWhere(
      (row) {
        if (row.isEmpty) return false;
        final first = row.first?.value?.toString().trim().toLowerCase() ?? '';
        return first == 'user id' || first == 'username';
      },
    );
    return MapEntry(
      name,
      rows
          .skip(math.max(0, start))
          .map(
            (row) => row.map((cell) => cell?.value?.toString() ?? '').toList(),
          )
          .toList(),
    );
  });
}

class _InAppExcelViewerPage extends StatefulWidget {
  const _InAppExcelViewerPage({required this.title, required this.workbook});

  final String title;
  final Map<String, List<List<String>>> workbook;

  @override
  State<_InAppExcelViewerPage> createState() => _InAppExcelViewerPageState();
}

class _InAppExcelViewerPageState extends State<_InAppExcelViewerPage> {
  bool _showFilters = true;
  String _statusFilter = 'all'; // 'all' | 'veg' | 'nonveg' | 'unverified'
  String _hostelFilter = 'all';
  TimeOfDay? _fromTime;
  TimeOfDay? _toTime;
  final _searchCtrl = TextEditingController();

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  List<String> _availableHostels(List<List<String>> normalized) {
    final set = <String>{...kDefaultTestHostels};
    for (final r in normalized) {
      if (r.length > 2 && r[2].trim().isNotEmpty) set.add(r[2].trim());
    }
    return set.toList()..sort();
  }

  List<List<String>> _applyFilters(List<List<String>> normalized) {
    final q = _searchCtrl.text.trim().toLowerCase();
    return normalized.where((r) {
      final statusKey = _normalizeMealStatus(r[3]);
      if (_statusFilter != 'all' && statusKey != _statusFilter) return false;
      if (_hostelFilter != 'all' && r[2] != _hostelFilter) return false;
      if (_fromTime != null || _toTime != null) {
        final dt = _parseReportDateTime(r[4]);
        if (dt == null) return false;
        final mins = dt.hour * 60 + dt.minute;
        if (_fromTime != null && mins < (_fromTime!.hour * 60 + _fromTime!.minute)) {
          return false;
        }
        if (_toTime != null && mins > (_toTime!.hour * 60 + _toTime!.minute)) {
          return false;
        }
      }
      if (q.isNotEmpty && !r.join(' ').toLowerCase().contains(q)) return false;
      return true;
    }).toList();
  }

  Future<void> _downloadReport(
    List<List<String>> normalized, {
    required bool filteredOnly,
  }) async {
    final targetRows = filteredOnly ? _applyFilters(normalized) : normalized;
    final bytes = await compute(encodeReport, [
      ['Username', 'Net ID', 'Hostel', 'Status', 'Time'],
      ...targetRows,
    ]);
    if (!mounted) return;
    if (bytes == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not encode Excel file')),
      );
      return;
    }
    final parts = <String>[];
    if (!filteredOnly) {
      parts.add('complete');
    } else {
      if (_statusFilter != 'all') parts.add(_statusFilter);
      if (_hostelFilter != 'all') {
        parts.add(_hostelFilter.toLowerCase().replaceAll(' ', '_'));
      }
      if (_fromTime != null || _toTime != null) parts.add('timerange');
      if (parts.isEmpty) parts.add('filtered');
    }
    final baseName = widget.title.replaceAll('.xlsx', '');
    final fileName = '${baseName}_${parts.join('_')}.xlsx';
    try {
      await const MethodChannel('hostel/reports').invokeMethod<void>('save', {
        'name': fileName,
        'bytes': Uint8List.fromList(bytes),
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Saved ${targetRows.length} rows to Downloads/$fileName'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Download failed: $e')));
    }
  }

  String _fmtTod(TimeOfDay? t) {
    if (t == null) return 'Any';
    final h12 = t.hour % 12 == 0 ? 12 : t.hour % 12;
    final ampm = t.hour >= 12 ? 'PM' : 'AM';
    return '${h12.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')} $ampm';
  }

  @override
  Widget build(BuildContext context) {
    final sheetNames = widget.workbook.keys.toList();
    if (sheetNames.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: Text(widget.title)),
        body: const Center(child: Text('Empty report')),
      );
    }
    return DefaultTabController(
      length: sheetNames.length,
      child: Scaffold(
        backgroundColor: const Color(0xFF0F172A),
        appBar: AppBar(
          backgroundColor: const Color(0xFF1E293B),
          foregroundColor: Colors.white,
          title: Row(
            children: [
              Image.asset(
                'assets/brand_logo.png',
                width: 30,
                height: 30,
                fit: BoxFit.contain,
              ),
              const SizedBox(width: 8),
              const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'HOSTEL 360',
                    style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
                  ),
                  Text(
                    'Meal Verification Report',
                    style: TextStyle(fontSize: 10.5, color: Color(0xFFCBD5E1)),
                  ),
                ],
              ),
            ],
          ),
          actions: [
            IconButton(
              tooltip: 'Filters',
              icon: Icon(
                Icons.filter_list,
                color: _showFilters ? const Color(0xFF38BDF8) : Colors.white,
              ),
              onPressed: () => setState(() => _showFilters = !_showFilters),
            ),
            Builder(
              builder: (tabContext) => PopupMenuButton<String>(
                tooltip: 'Download',
                icon: const Icon(Icons.download, color: Colors.white),
                onSelected: (choice) {
                  final name =
                      sheetNames[DefaultTabController.of(tabContext).index];
                  final normalized = _normalizeReportRows(widget.workbook[name]!);
                  _downloadReport(
                    normalized,
                    filteredOnly: choice == 'filtered',
                  );
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(
                    value: 'filtered',
                    child: Text('Download filtered report'),
                  ),
                  PopupMenuItem(
                    value: 'complete',
                    child: Text('Download complete report'),
                  ),
                ],
              ),
            ),
          ],
          bottom: sheetNames.length > 1
              ? TabBar(
                  isScrollable: true,
                  tabs: sheetNames.map((s) => Tab(text: s)).toList(),
                )
              : null,
        ),
        body: TabBarView(
          children: sheetNames.map((name) {
            final normalized = _normalizeReportRows(widget.workbook[name]!);
            final hostels = _availableHostels(normalized);
            final filtered = _applyFilters(normalized);
            final vegCount = filtered.where((r) => _normalizeMealStatus(r[3]) == 'veg').length;
            final nonVegCount = filtered.where((r) => _normalizeMealStatus(r[3]) == 'nonveg').length;
            final unverifiedCount = filtered.where((r) => _normalizeMealStatus(r[3]) == 'unverified').length;

            return Column(
              children: [
                if (_showFilters)
                  Container(
                    color: const Color(0xFF1E293B),
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        TextField(
                          controller: _searchCtrl,
                          onChanged: (_) => setState(() {}),
                          style: const TextStyle(color: Colors.white, fontSize: 13),
                          decoration: const InputDecoration(
                            hintText: 'Search username, Net ID, hostel, or time...',
                            hintStyle: TextStyle(color: Color(0xFF94A3B8)),
                            prefixIcon: Icon(Icons.search, size: 18, color: Color(0xFF94A3B8)),
                            isDense: true,
                            border: OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 8),
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              for (final opt in const [
                                ('all', 'All', Color(0xFF0078D4)),
                                ('veg', 'Veg', Color(0xFF16A34A)),
                                ('nonveg', 'Non-Veg', Color(0xFFEA580C)),
                                ('unverified', 'Not Verified', Color(0xFF64748B)),
                              ])
                                Padding(
                                  padding: const EdgeInsets.only(right: 6),
                                  child: ChoiceChip(
                                    label: Text(opt.$2, style: const TextStyle(fontSize: 12)),
                                    selected: _statusFilter == opt.$1,
                                    selectedColor: opt.$3,
                                    onSelected: (_) => setState(() => _statusFilter = opt.$1),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            DropdownButton<String>(
                              value: hostels.contains(_hostelFilter) ? _hostelFilter : 'all',
                              dropdownColor: const Color(0xFF1E293B),
                              style: const TextStyle(color: Colors.white, fontSize: 12),
                              underline: const SizedBox.shrink(),
                              items: [
                                const DropdownMenuItem(value: 'all', child: Text('All Hostels')),
                                for (final h in hostels)
                                  DropdownMenuItem(value: h, child: Text(h)),
                              ],
                              onChanged: (v) => setState(() => _hostelFilter = v ?? 'all'),
                            ),
                            OutlinedButton.icon(
                              onPressed: () async {
                                final picked = await showTimePicker(
                                  context: context,
                                  initialTime: _fromTime ?? const TimeOfDay(hour: 7, minute: 0),
                                );
                                if (picked != null && mounted) {
                                  setState(() => _fromTime = picked);
                                }
                              },
                              icon: const Icon(Icons.schedule, size: 15),
                              label: Text('From: ${_fmtTod(_fromTime)}', style: const TextStyle(fontSize: 12)),
                            ),
                            OutlinedButton.icon(
                              onPressed: () async {
                                final picked = await showTimePicker(
                                  context: context,
                                  initialTime: _toTime ?? const TimeOfDay(hour: 22, minute: 0),
                                );
                                if (picked != null && mounted) {
                                  setState(() => _toTime = picked);
                                }
                              },
                              icon: const Icon(Icons.schedule, size: 15),
                              label: Text('To: ${_fmtTod(_toTime)}', style: const TextStyle(fontSize: 12)),
                            ),
                            if (_fromTime != null || _toTime != null || _hostelFilter != 'all' || _statusFilter != 'all')
                              TextButton(
                                onPressed: () => setState(() {
                                  _fromTime = null;
                                  _toTime = null;
                                  _hostelFilter = 'all';
                                  _statusFilter = 'all';
                                  _searchCtrl.clear();
                                }),
                                child: const Text('Clear', style: TextStyle(fontSize: 12)),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                Builder(
                  builder: (context) {
                    DateTime? firstDt;
                    DateTime? lastDt;
                    for (final r in normalized) {
                      final dt = _parseReportDateTime(r[4]);
                      if (dt != null) {
                        if (firstDt == null || dt.isBefore(firstDt)) firstDt = dt;
                        if (lastDt == null || dt.isAfter(lastDt)) lastDt = dt;
                      }
                    }
                    final verifiedCount = vegCount + nonVegCount;
                    final totalDate = _formatFullDayDate(firstDt ?? DateTime.now());
                    final timeRange = (firstDt != null && lastDt != null)
                        ? '${_formatTime12(firstDt)} – ${_formatTime12(lastDt)}'
                        : '—';

                    Widget statCell(String label, int value, Color color) => Expanded(
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
                        decoration: BoxDecoration(
                          border: Border.all(color: const Color(0xFF334155), width: 0.6),
                        ),
                        child: Column(
                          children: [
                            Text(
                              '$value',
                              style: TextStyle(
                                color: color,
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Color(0xFFCBD5E1),
                                fontSize: 10,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );

                    return Container(
                      width: double.infinity,
                      color: const Color(0xFF0F172A),
                      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                      child: Container(
                        decoration: BoxDecoration(
                          color: const Color(0xFF1E293B),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFF334155)),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: Column(
                          children: [
                            Padding(
                              padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Image.asset(
                                    'assets/brand_logo.png',
                                    width: 38,
                                    height: 38,
                                    fit: BoxFit.contain,
                                  ),
                                  const SizedBox(width: 10),
                                  const Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'HOSTEL 360',
                                          style: TextStyle(
                                            color: Colors.white,
                                            fontSize: 17,
                                            fontWeight: FontWeight.w900,
                                            letterSpacing: 1.0,
                                          ),
                                        ),
                                        SizedBox(height: 2),
                                        Text(
                                          'Meal Verification Report',
                                          style: TextStyle(
                                            color: Color(0xFF94A3B8),
                                            fontSize: 11,
                                            fontWeight: FontWeight.w500,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  Column(
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                      Text(
                                        totalDate,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        'Time: $timeRange',
                                        style: const TextStyle(
                                          color: Color(0xFFCBD5E1),
                                          fontSize: 11,
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            Row(
                              children: [
                                statCell('Total', filtered.length, Colors.white),
                                statCell('Verified', verifiedCount, const Color(0xFF38BDF8)),
                                statCell('Not Verified', unverifiedCount, const Color(0xFF94A3B8)),
                                statCell('Veg', vegCount, const Color(0xFF4ADE80)),
                                statCell('Non-Veg', nonVegCount, const Color(0xFFFB923C)),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: SizedBox(
                      width: 780,
                      child: ListView.builder(
                        itemCount: filtered.length + 1,
                        itemBuilder: (context, i) {
                          if (i == 0) {
                            const hdrs = ['Username', 'Net ID', 'Hostel', 'Status', 'Time'];
                            return ColoredBox(
                              color: const Color(0xFF1E293B),
                              child: Row(
                                children: hdrs
                                    .map(
                                      (h) => Expanded(
                                        child: Padding(
                                          padding: const EdgeInsets.all(10),
                                          child: Text(
                                            h,
                                            style: const TextStyle(
                                              color: Colors.white,
                                              fontWeight: FontWeight.w700,
                                              fontSize: 12,
                                            ),
                                          ),
                                        ),
                                      ),
                                    )
                                    .toList(),
                              ),
                            );
                          }
                          final row = filtered[i - 1];
                          final statusKey = _normalizeMealStatus(row[3]);
                          final badgeBg = statusKey == 'veg'
                              ? const Color(0xFFDCFCE7)
                              : statusKey == 'nonveg'
                              ? const Color(0xFFFFEDD5)
                              : const Color(0xFFF1F5F9);
                          final badgeFg = statusKey == 'veg'
                              ? const Color(0xFF166534)
                              : statusKey == 'nonveg'
                              ? const Color(0xFF9A3412)
                              : const Color(0xFF475569);

                          return ColoredBox(
                            color: i.isOdd ? const Color(0xFF0F172A) : const Color(0xFF1E293B),
                            child: Row(
                              children: List.generate(5, (c) {
                                final text = c < row.length ? row[c] : '';
                                return Expanded(
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                    child: c == 3
                                        ? Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                            decoration: BoxDecoration(
                                              color: badgeBg,
                                              borderRadius: BorderRadius.circular(6),
                                            ),
                                            child: Text(
                                              text,
                                              textAlign: TextAlign.center,
                                              style: TextStyle(
                                                color: badgeFg,
                                                fontWeight: FontWeight.w700,
                                                fontSize: 11,
                                              ),
                                            ),
                                          )
                                        : Text(
                                            text,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(color: Colors.white, fontSize: 12),
                                          ),
                                  ),
                                );
                              }),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                ),
              ],
            );
          }).toList(),
        ),
      ),
    );
  }
}

class ThemeRevealHost extends StatefulWidget {
  const ThemeRevealHost({super.key, required this.child});
  final Widget child;

  @override
  State<ThemeRevealHost> createState() => ThemeRevealHostState();
}

class ThemeRevealHostState extends State<ThemeRevealHost>
    with SingleTickerProviderStateMixin {
  final GlobalKey _boundaryKey = GlobalKey();
  late final AnimationController _controller;
  ui.Image? _snapshot;
  Offset _origin = Offset.zero;
  bool _animating = false;

  @override
  void initState() {
    super.initState();
    _controller =
        AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 520),
        )..addStatusListener((status) {
          if (status == AnimationStatus.completed) {
            final old = _snapshot;
            if (mounted) {
              setState(() {
                _snapshot = null;
                _animating = false;
              });
            } else {
              _snapshot = null;
              _animating = false;
            }
            old?.dispose();
          }
        });
  }

  @override
  void dispose() {
    _controller.dispose();
    _snapshot?.dispose();
    super.dispose();
  }

  Future<void> toggle(Offset origin, ThemeMode nextMode) async {
    if (_animating) {
      appThemeMode.value = nextMode;
      return;
    }
    try {
      final boundary =
          _boundaryKey.currentContext?.findRenderObject()
              as RenderRepaintBoundary?;
      if (boundary == null) {
        appThemeMode.value = nextMode;
        return;
      }
      final dpr = MediaQuery.devicePixelRatioOf(context);
      final image = await boundary.toImage(pixelRatio: dpr);
      if (!mounted) {
        image.dispose();
        return;
      }
      setState(() {
        _snapshot = image;
        _origin = origin;
        _animating = true;
      });
      _controller.value = 0;
      appThemeMode.value = nextMode;
      // Wait one frame so the new theme renders cleanly behind the snapshot.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _animating) {
          _controller.forward(from: 0);
        }
      });
    } catch (_) {
      appThemeMode.value = nextMode;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        RepaintBoundary(key: _boundaryKey, child: widget.child),
        if (_snapshot != null)
          IgnorePointer(
            child: AnimatedBuilder(
              animation: _controller,
              builder: (context, _) {
                final t = Curves.easeInOutCubic.transform(_controller.value);
                return ClipPath(
                  clipper: _InverseCircleClipper(origin: _origin, progress: t),
                  child: RawImage(
                    image: _snapshot,
                    fit: BoxFit.cover,
                    width: double.infinity,
                    height: double.infinity,
                  ),
                );
              },
            ),
          ),
      ],
    );
  }
}

class _InverseCircleClipper extends CustomClipper<Path> {
  _InverseCircleClipper({required this.origin, required this.progress});

  final Offset origin;
  final double progress;

  @override
  Path getClip(Size size) {
    final dx = math.max(origin.dx, size.width - origin.dx);
    final dy = math.max(origin.dy, size.height - origin.dy);
    final maxRadius = math.sqrt(dx * dx + dy * dy);
    final radius = maxRadius * progress;

    final path = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addOval(Rect.fromCircle(center: origin, radius: radius));
    return path;
  }

  @override
  bool shouldReclip(covariant _InverseCircleClipper oldClipper) {
    return oldClipper.progress != progress || oldClipper.origin != origin;
  }
}

// ---------------------------------------------------------------------------
// Liquid Tabs (surface-tension spring pill with dual-clipped labels)
// ---------------------------------------------------------------------------
class LiquidTabs extends StatefulWidget {
  const LiquidTabs({
    super.key,
    required this.tabs,
    required this.selectedIndex,
    required this.onSelected,
    required this.trackColor,
    required this.borderColor,
    required this.indicatorColor,
    required this.inactiveTextColor,
    required this.activeTextColor,
    this.height = 44,
  });

  final List<String> tabs;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final Color trackColor;
  final Color borderColor;
  final Color indicatorColor;
  final Color inactiveTextColor;
  final Color activeTextColor;
  final double height;

  @override
  State<LiquidTabs> createState() => _LiquidTabsState();
}

class _LiquidTabsState extends State<LiquidTabs>
    with SingleTickerProviderStateMixin {
  late final AnimationController _anim;
  double _fromStart = 0;
  double _fromEnd = 1;
  double _toStart = 0;
  double _toEnd = 1;
  bool _initialized = false;

  @override
  void initState() {
    super.initState();
    _anim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 320),
    )..value = 1.0;
  }

  @override
  void didUpdateWidget(covariant LiquidTabs oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedIndex != widget.selectedIndex) {
      _animateTo(widget.selectedIndex);
    }
  }

  void _animateTo(int targetIdx) {
    final t = _anim.value;
    final curStart = _lerpStart(t);
    final curEnd = _lerpEnd(t);
    final n = widget.tabs.length;
    final tabW = 1.0 / n;
    _fromStart = curStart;
    _fromEnd = curEnd;
    _toStart = targetIdx * tabW;
    _toEnd = (targetIdx + 1) * tabW;

    if (MediaQuery.disableAnimationsOf(context)) {
      _anim.value = 1.0;
      setState(() {});
      return;
    }
    _anim.forward(from: 0);
  }

  double _lerpStart(double t) {
    final movingRight = _toStart >= _fromStart;
    // Front edge leads, trailing edge follows smoothly (no overshoot)
    final curve = movingRight ? Curves.easeInOutCubic : Curves.easeOutCubic;
    final lag = movingRight ? ((t - 0.14) / 0.86).clamp(0.0, 1.0) : t;
    return _fromStart + (_toStart - _fromStart) * curve.transform(lag);
  }

  double _lerpEnd(double t) {
    final movingRight = _toEnd >= _fromEnd;
    final curve = movingRight ? Curves.easeOutCubic : Curves.easeInOutCubic;
    final lag = movingRight ? t : ((t - 0.14) / 0.86).clamp(0.0, 1.0);
    return _fromEnd + (_toEnd - _fromEnd) * curve.transform(lag);
  }

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final n = widget.tabs.length;
    if (!_initialized && n > 0) {
      final tabW = 1.0 / n;
      _fromStart = _toStart = widget.selectedIndex * tabW;
      _fromEnd = _toEnd = (widget.selectedIndex + 1) * tabW;
      _initialized = true;
    }

    return Container(
      height: widget.height,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: widget.trackColor,
        borderRadius: BorderRadius.circular(widget.height / 2),
        border: Border.all(color: widget.borderColor),
      ),
      child: AnimatedBuilder(
        animation: _anim,
        builder: (context, _) {
          final t = _anim.value;
          final s = _lerpStart(t);
          final e = _lerpEnd(t);
          final tabW = 1.0 / n;
          final stretch = ((e - s) - tabW).clamp(0.0, 0.45);
          // Waist pinches up to 20% while stretched, fills back in at rest
          final pinch = (stretch / 0.45) * 0.20;

          Widget buildLabels(Color color) => Row(
            children: List.generate(n, (i) {
              return Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    if (i != widget.selectedIndex) {
                      widget.onSelected(i);
                    }
                  },
                  child: Center(
                    child: Text(
                      widget.tabs[i],
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: color,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              );
            }),
          );

          return Stack(
            children: [
              // Liquid indicator pill
              Positioned.fill(
                child: ClipPath(
                  clipper: _LiquidPillClipper(
                    startFrac: s,
                    endFrac: e,
                    pinch: pinch,
                  ),
                  child: ColoredBox(color: widget.indicatorColor),
                ),
              ),
              // Inactive labels underneath
              Positioned.fill(child: buildLabels(widget.inactiveTextColor)),
              // Active labels clipped to exact liquid pill outline
              Positioned.fill(
                child: IgnorePointer(
                  child: ClipPath(
                    clipper: _LiquidPillClipper(
                      startFrac: s,
                      endFrac: e,
                      pinch: pinch,
                    ),
                    child: buildLabels(widget.activeTextColor),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _LiquidPillClipper extends CustomClipper<Path> {
  _LiquidPillClipper({
    required this.startFrac,
    required this.endFrac,
    required this.pinch,
  });

  final double startFrac;
  final double endFrac;
  final double pinch;

  @override
  Path getClip(Size size) {
    final left = (startFrac * size.width).clamp(0.0, size.width);
    final right = (endFrac * size.width).clamp(left + 8.0, size.width);
    final h = size.height;
    final r = h / 2;
    final midX = (left + right) / 2;
    final pinchPx = (h * pinch) / 2;

    if (pinchPx < 0.5) {
      return Path()..addRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(left, 0, right, h),
          Radius.circular(r),
        ),
      );
    }

    final path = Path()
      ..moveTo(left + r, 0)
      ..quadraticBezierTo(midX, pinchPx, right - r, 0)
      ..arcToPoint(Offset(right - r, h), radius: Radius.circular(r))
      ..quadraticBezierTo(midX, h - pinchPx, left + r, h)
      ..arcToPoint(Offset(left + r, 0), radius: Radius.circular(r))
      ..close();
    return path;
  }

  @override
  bool shouldReclip(covariant _LiquidPillClipper oldClipper) {
    return oldClipper.startFrac != startFrac ||
        oldClipper.endFrac != endFrac ||
        oldClipper.pinch != pinch;
  }
}

class _LiquidBottomNavBar extends StatefulWidget {
  const _LiquidBottomNavBar({
    required this.selectedIndex,
    required this.onSelected,
    required this.isDark,
  });

  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final bool isDark;

  @override
  State<_LiquidBottomNavBar> createState() => _LiquidBottomNavBarState();
}

class _LiquidBottomNavBarState extends State<_LiquidBottomNavBar>
    with SingleTickerProviderStateMixin {
  static const _items = [
    (Icons.home_outlined, Icons.home, 'Home'),
    (Icons.restaurant_outlined, Icons.restaurant, 'Mess'),
    (Icons.person_outline, Icons.person, 'Profile'),
  ];

  late final AnimationController _anim;
  double _fromStart = 0;
  double _fromEnd = 1 / 3;
  double _toStart = 0;
  double _toEnd = 1 / 3;
  bool _initialized = false;

  @override
  void initState() {
    super.initState();
    _anim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 320),
    )..value = 1.0;
  }

  @override
  void didUpdateWidget(covariant _LiquidBottomNavBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedIndex != widget.selectedIndex) {
      final t = _anim.value;
      _fromStart = _lerpStart(t);
      _fromEnd = _lerpEnd(t);
      final tabW = 1.0 / _items.length;
      _toStart = widget.selectedIndex * tabW;
      _toEnd = (widget.selectedIndex + 1) * tabW;
      if (MediaQuery.disableAnimationsOf(context)) {
        _anim.value = 1.0;
        setState(() {});
      } else {
        _anim.forward(from: 0);
      }
    }
  }

  double _lerpStart(double t) {
    final movingRight = _toStart >= _fromStart;
    // Front edge leads, trailing edge follows smoothly (no overshoot)
    final curve = movingRight ? Curves.easeInOutCubic : Curves.easeOutCubic;
    final lag = movingRight ? ((t - 0.14) / 0.86).clamp(0.0, 1.0) : t;
    return _fromStart + (_toStart - _fromStart) * curve.transform(lag);
  }

  double _lerpEnd(double t) {
    final movingRight = _toEnd >= _fromEnd;
    final curve = movingRight ? Curves.easeOutCubic : Curves.easeInOutCubic;
    final lag = movingRight ? t : ((t - 0.14) / 0.86).clamp(0.0, 1.0);
    return _fromEnd + (_toEnd - _fromEnd) * curve.transform(lag);
  }

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final n = _items.length;
    if (!_initialized) {
      final tabW = 1.0 / n;
      _fromStart = _toStart = widget.selectedIndex * tabW;
      _fromEnd = _toEnd = (widget.selectedIndex + 1) * tabW;
      _initialized = true;
    }

    final unselectedColor = widget.isDark
        ? const Color(0xFFC7CBD1)
        : const Color(0xFF475569);
    final activeLabelColor = widget.isDark
        ? const Color(0xFFF5F5F7)
        : const Color(0xFF0F172A);

    return SizedBox(
      height: 66,
      child: AnimatedBuilder(
        animation: _anim,
        builder: (context, _) {
          final t = _anim.value;
          final s = _lerpStart(t);
          final e = _lerpEnd(t);
          final tabW = 1.0 / n;

          return LayoutBuilder(
            builder: (context, constraints) {
              const pillW = 62.0;
              final usableW = constraints.maxWidth;
              final pillCenterX = ((s + e) / 2.0) * usableW;
              final stretchPx = ((e - s) - tabW).abs() * 24.0;
              final curW = pillW + stretchPx;
              final curLeft = pillCenterX - curW / 2;

              return Stack(
                children: [
                  Positioned(
                    top: 6,
                    left: curLeft.clamp(6.0, usableW - curW - 6.0),
                    width: curW,
                    height: 34,
                    child: Container(
                      decoration: BoxDecoration(
                        color: const Color(0xFF0078D4),
                        borderRadius: BorderRadius.circular(17),
                      ),
                    ),
                  ),
                  Row(
                    children: List.generate(n, (i) {
                      final selected = i == widget.selectedIndex;
                      final (icon, selectedIcon, label) = _items[i];
                      return Expanded(
                        child: GestureDetector(
                          onTap: () => widget.onSelected(i),
                          behavior: HitTestBehavior.opaque,
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.start,
                            children: [
                              const SizedBox(height: 6),
                              SizedBox(
                                height: 34,
                                child: Center(
                                  child: AnimatedScale(
                                    scale: selected ? 1.08 : 1.0,
                                    duration: const Duration(milliseconds: 220),
                                    curve: Curves.easeOutCubic,
                                    child: Icon(
                                      selected ? selectedIcon : icon,
                                      color: selected
                                          ? Colors.white
                                          : unselectedColor,
                                      size: 26,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 3),
                              AnimatedDefaultTextStyle(
                                duration: const Duration(milliseconds: 180),
                                style: TextStyle(
                                  color: selected
                                      ? activeLabelColor
                                      : unselectedColor,
                                  fontSize: 12,
                                  fontWeight: selected
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                ),
                                child: Text(label),
                              ),
                            ],
                          ),
                        ),
                      );
                    }),
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }
}

class _QrScannerStatusPainter extends CustomPainter {
  const _QrScannerStatusPainter({
    required this.color,
    required this.isOpen,
    required this.isVerified,
    required this.isSyncing,
  });

  final Color color;
  final bool isOpen;
  final bool isVerified;
  final bool isSyncing;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    // Slight organic tilt so it reads like a notebook pen doodle, not a UI icon
    canvas.save();
    canvas.translate(w / 2, h / 2);
    canvas.rotate(0.075);
    canvas.translate(-w / 2, -h / 2);

    final mainPen = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.85
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final finePen = Paint()
      ..color = color.withValues(alpha: 0.72)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.15
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    void sketchLine(Offset a, Offset b, double bend, Paint p) {
      final mid = Offset((a.dx + b.dx) / 2, (a.dy + b.dy) / 2 + bend);
      final path = Path()
        ..moveTo(a.dx, a.dy)
        ..quadraticBezierTo(mid.dx, mid.dy, b.dx, b.dy);
      canvas.drawPath(path, p);
    }

    void sketchRect(Rect r, Paint p, {double wibble = 0.7}) {
      sketchLine(r.topLeft, r.topRight, -wibble, p);
      sketchLine(r.topRight, r.bottomRight, wibble * 0.6, p);
      sketchLine(r.bottomRight, r.bottomLeft, wibble, p);
      sketchLine(r.bottomLeft, r.topLeft, -wibble * 0.6, p);
    }

    // Loose hand-drawn scanner viewfinder corner brackets
    final bl = w * 0.25;
    // Top-left
    sketchLine(Offset(5, bl), Offset(6, 7), -0.8, mainPen);
    sketchLine(Offset(6, 7), Offset(bl, 6), 0.7, mainPen);
    sketchLine(Offset(8, bl - 3), Offset(8.5, 9.5), 0.4, finePen);
    // Top-right
    sketchLine(Offset(w - bl, 6), Offset(w - 6, 6.5), -0.7, mainPen);
    sketchLine(Offset(w - 6, 6.5), Offset(w - 5.5, bl), 0.8, mainPen);
    // Bottom-left
    sketchLine(Offset(5.5, h - bl), Offset(6, h - 6), 0.7, mainPen);
    sketchLine(Offset(6, h - 6), Offset(bl, h - 6.5), -0.6, mainPen);
    // Bottom-right
    sketchLine(Offset(w - bl, h - 6.5), Offset(w - 6, h - 6), 0.7, mainPen);
    sketchLine(Offset(w - 6, h - 6), Offset(w - 5.5, h - bl), -0.7, mainPen);
    sketchLine(Offset(w - 8.5, h - bl + 3), Offset(w - 8, h - 8.5), 0.4, finePen);

    if (isVerified) {
      final check = Path()
        ..moveTo(w * 0.27, h * 0.51)
        ..quadraticBezierTo(w * 0.36, h * 0.62, w * 0.44, h * 0.68)
        ..quadraticBezierTo(w * 0.58, h * 0.48, w * 0.74, h * 0.33);
      canvas.drawPath(check, mainPen..strokeWidth = 2.4);
      final echo = Path()
        ..moveTo(w * 0.29, h * 0.54)
        ..quadraticBezierTo(w * 0.38, h * 0.64, w * 0.45, h * 0.70)
        ..quadraticBezierTo(w * 0.60, h * 0.50, w * 0.76, h * 0.36);
      canvas.drawPath(echo, finePen);
      canvas.restore();
      return;
    }

    // Hand-sketched QR finder squares (outline-only, organic wobble)
    void finder(double x, double y, double s) {
      sketchRect(Rect.fromLTWH(x, y, s, s), mainPen, wibble: 0.6);
      sketchRect(
        Rect.fromLTWH(x + 4.4, y + 4.4, s - 8.8, s - 8.8),
        finePen,
        wibble: 0.4,
      );
    }

    final pad = w * 0.19;
    final box = w * 0.225;
    finder(pad, pad, box);
    finder(w - pad - box, pad, box);
    finder(pad, h - pad - box, box);

    // Loose hand-drawn QR dots/ticks inside bottom-right quadrant
    final dx = w - pad - box;
    final dy = h - pad - box;
    sketchRect(Rect.fromLTWH(dx + 1, dy + 1, 5.5, 5.5), finePen, wibble: 0.35);
    sketchRect(Rect.fromLTWH(dx + 10.5, dy + 1.5, 5.5, 5.5), finePen, wibble: 0.35);
    sketchRect(Rect.fromLTWH(dx + 10, dy + 10.5, 5.5, 5.5), finePen, wibble: 0.35);
    sketchRect(Rect.fromLTWH(dx + 1.5, dy + 10, 5.5, 5.5), finePen, wibble: 0.35);

    // Tiny loose middle dashes for doodle QR feel
    sketchLine(Offset(w * 0.47, h * 0.32), Offset(w * 0.52, h * 0.32), -0.4, finePen);
    sketchLine(Offset(w * 0.34, h * 0.49), Offset(w * 0.42, h * 0.49), 0.4, finePen);
    sketchLine(Offset(w * 0.58, h * 0.49), Offset(w * 0.66, h * 0.49), -0.4, finePen);

    // Gentle doodle scan rays when open, soft diagonal slash when closed
    if (isOpen) {
      sketchLine(Offset(2, h * 0.50), Offset(w - 2, h * 0.495), -0.8, mainPen);
      sketchLine(Offset(w * 0.12, h * 0.55), Offset(w * 0.30, h * 0.55), 0.4, finePen);
      sketchLine(Offset(w * 0.70, h * 0.45), Offset(w * 0.88, h * 0.45), -0.4, finePen);
    } else if (!isSyncing) {
      sketchLine(
        Offset(w * 0.12, h * 0.88),
        Offset(w * 0.88, h * 0.12),
        -1.2,
        mainPen..strokeWidth = 2.0,
      );
      sketchLine(
        Offset(w * 0.16, h * 0.90),
        Offset(w * 0.86, h * 0.16),
        0.7,
        finePen,
      );
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _QrScannerStatusPainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.isOpen != isOpen ||
      oldDelegate.isVerified != isVerified ||
      oldDelegate.isSyncing != isSyncing;
}

void _openZoomedNoticeImage(BuildContext context, String imageUrl) {
  Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) => Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: Colors.black,
          foregroundColor: Colors.white,
          elevation: 0,
        ),
        body: Center(
          child: InteractiveViewer(
            minScale: 1.0,
            maxScale: 4.5,
            child: Image.network(
              imageUrl,
              width: double.infinity,
              fit: BoxFit.contain,
            ),
          ),
        ),
      ),
    ),
  );
}

class _AutoLandscapeNoticeImage extends StatefulWidget {
  const _AutoLandscapeNoticeImage({
    required this.url,
    required this.height,
    required this.backgroundColor,
  });

  final String url;
  final double height;
  final Color backgroundColor;

  @override
  State<_AutoLandscapeNoticeImage> createState() =>
      _AutoLandscapeNoticeImageState();
}

class _AutoLandscapeNoticeImageState extends State<_AutoLandscapeNoticeImage> {
  ImageStream? _stream;
  ImageStreamListener? _listener;
  bool _isPortrait = false;
  bool _resolved = false;

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  @override
  void didUpdateWidget(covariant _AutoLandscapeNoticeImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) {
      _detach();
      _isPortrait = false;
      _resolved = false;
      _resolve();
    }
  }

  void _resolve() {
    final stream = NetworkImage(widget.url).resolve(ImageConfiguration.empty);
    final listener = ImageStreamListener(
      (ImageInfo info, bool _) {
        final portrait = info.image.height > info.image.width;
        if (!mounted) return;
        if (!_resolved || _isPortrait != portrait) {
          setState(() {
            _isPortrait = portrait;
            _resolved = true;
          });
        }
      },
      onError: (_, _) {
        if (mounted && !_resolved) {
          setState(() => _resolved = true);
        }
      },
    );
    _stream = stream;
    _listener = listener;
    stream.addListener(listener);
  }

  void _detach() {
    if (_stream != null && _listener != null) {
      _stream!.removeListener(_listener!);
    }
    _stream = null;
    _listener = null;
  }

  @override
  void dispose() {
    _detach();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final img = Image.network(
      widget.url,
      fit: BoxFit.contain,
      loadingBuilder: (context, child, progress) {
        if (progress == null) return child;
        return const Center(
          child: SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        );
      },
      errorBuilder: (_, _, _) => const SizedBox.shrink(),
    );

    return Container(
      width: double.infinity,
      height: widget.height,
      color: widget.backgroundColor,
      alignment: Alignment.center,
      child: _isPortrait ? RotatedBox(quarterTurns: 1, child: img) : img,
    );
  }
}

class _IdBarcodePainter extends CustomPainter {
  const _IdBarcodePainter({required this.seed, required this.color});

  final String seed;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color.withValues(alpha: 0.78);
    var hash = 0x811C9DC5;
    for (final code in seed.codeUnits) {
      hash ^= code;
      hash = (hash * 0x01000193) & 0xFFFFFFFF;
    }
    var x = 0.0;
    var i = 0;
    while (x < size.width) {
      hash = (hash * 1664525 + 1013904223) & 0xFFFFFFFF;
      final isEdge = i < 2 || x > size.width - 7;
      final barW = isEdge ? 1.8 : (hash % 3 == 0 ? 2.4 : (hash % 2 == 0 ? 1.2 : 1.6));
      final gapW = isEdge ? 1.8 : (hash % 4 == 0 ? 2.6 : 1.4);
      if (x + barW <= size.width) {
        canvas.drawRect(Rect.fromLTWH(x, 0, barW, size.height), paint);
      }
      x += barW + gapW;
      i++;
    }
  }

  @override
  bool shouldRepaint(covariant _IdBarcodePainter oldDelegate) =>
      oldDelegate.seed != seed || oldDelegate.color != color;
}
