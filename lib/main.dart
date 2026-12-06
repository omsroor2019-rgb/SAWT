import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' as http;
import 'package:livekit_client/livekit_client.dart' hide Session, ConnectionState;
import 'package:permission_handler/permission_handler.dart';

const _bg = Color(0xFF090B18);
const _panel = Color(0xFF15182B);
const _panel2 = Color(0xFF1B2038);
const _purple = Color(0xFF8B63FF);
const _blue = Color(0xFF438BFF);
const _pink = Color(0xFFE66CC7);
const _text = Color(0xFFF5F4FF);
const _muted = Color(0xFF969AB8);
const _gold = Color(0xFFF0C66E);

class AppConfig {
  static const apiKey = String.fromEnvironment('SAWT_FIREBASE_API_KEY');
  static const appId = String.fromEnvironment('SAWT_FIREBASE_APP_ID');
  static const senderId = String.fromEnvironment('SAWT_FIREBASE_SENDER_ID');
  static const projectId = String.fromEnvironment('SAWT_FIREBASE_PROJECT_ID');
  static const webClientId = String.fromEnvironment('SAWT_GOOGLE_WEB_CLIENT_ID');
  static const apiBaseUrl = String.fromEnvironment('SAWT_API_BASE_URL');
  static const supabasePublishableKey = String.fromEnvironment('SAWT_SUPABASE_PUBLISHABLE_KEY');

  static bool get hasFirebase =>
      apiKey.isNotEmpty && appId.isNotEmpty && senderId.isNotEmpty && projectId.isNotEmpty;
  static bool get hasApi => apiBaseUrl.startsWith('https://');
}

class Runtime {
  static bool firebaseReady = false;

  static Future<void> initialize() async {
    if (!AppConfig.hasFirebase) return;
    try {
      await Firebase.initializeApp(
        options: const FirebaseOptions(
          apiKey: AppConfig.apiKey,
          appId: AppConfig.appId,
          messagingSenderId: AppConfig.senderId,
          projectId: AppConfig.projectId,
        ),
      );
      firebaseReady = true;
    } catch (error) {
      debugPrint('SAWT Firebase initialization failed: $error');
    }
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Runtime.initialize();
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    systemNavigationBarColor: _bg,
    statusBarIconBrightness: Brightness.light,
    systemNavigationBarIconBrightness: Brightness.light,
  ));
  runApp(const SawtApp());
}

class SawtApp extends StatelessWidget {
  const SawtApp({super.key});

  @override
  Widget build(BuildContext context) {
    final base = ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      scaffoldBackgroundColor: _bg,
      colorScheme: ColorScheme.fromSeed(
        seedColor: _purple,
        brightness: Brightness.dark,
        surface: _panel,
      ),
    );
    return MaterialApp(
      title: 'SAWT | صَوْت',
      debugShowCheckedModeBanner: false,
      theme: base.copyWith(
        textTheme: base.textTheme.apply(
          fontFamily: GoogleFonts.cairo().fontFamily,
          bodyColor: _text,
          displayColor: _text,
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: Colors.transparent,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          foregroundColor: _text,
        ),
        snackBarTheme: SnackBarThemeData(
          backgroundColor: _panel2,
          contentTextStyle: GoogleFonts.cairo(color: _text, fontWeight: FontWeight.w600),
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        ),
      ),
      builder: (context, child) => Directionality(
        textDirection: TextDirection.rtl,
        child: child ?? const SizedBox.shrink(),
      ),
      home: const AuthGate(),
    );
  }
}

class AuthGate extends StatefulWidget {
  const AuthGate({super.key});

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  bool _preview = false;

  void _startFreeTrial() {
    if (!Runtime.firebaseReady) {
      setState(() => _preview = true);
      return;
    }
    unawaited(_signInAnonymouslyForTrial());
  }

  Future<void> _signInAnonymouslyForTrial() async {
    try {
      await FirebaseAuth.instance.signInAnonymously();
    } catch (error) {
      if (mounted) {
        _toast(
          context,
          'تعذر بدء الغرفة الصوتية كضيف. فعّل Anonymous من Firebase Authentication ثم حاول مجدداً.',
        );
        debugPrint('SAWT anonymous sign-in failed: $error');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!Runtime.firebaseReady) {
      return _preview
          ? const HomeShell(user: null, demoMode: true)
          : WelcomeScreen(
              firebaseReady: false,
              onPreview: _startFreeTrial,
            );
    }
    return StreamBuilder<User?>(
      stream: FirebaseAuth.instance.authStateChanges(),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const LoadingScreen();
        }
        final user = snapshot.data;
        if (user == null) {
          return WelcomeScreen(
            firebaseReady: true,
            onPreview: _startFreeTrial,
          );
        }
        return HomeShell(user: user, demoMode: false);
      },
    );
  }
}

class GoogleAuthService {
  static bool _initialized = false;

  static Future<void> signIn() async {
    if (!Runtime.firebaseReady) throw Exception('إعداد Firebase غير مكتمل بعد.');
    if (!_initialized) {
      await GoogleSignIn.instance.initialize(
        serverClientId: AppConfig.webClientId.isEmpty ? null : AppConfig.webClientId,
      );
      _initialized = true;
    }
    final account = await GoogleSignIn.instance.authenticate();
    final googleAuth = account.authentication;
    final idToken = googleAuth.idToken;
    if (idToken == null || idToken.isEmpty) {
      throw Exception('لم يصل رمز Google. تأكد من إعداد OAuth وSHA-1 في Firebase.');
    }
    final credential = GoogleAuthProvider.credential(idToken: idToken);
    final result = await FirebaseAuth.instance.signInWithCredential(credential);
    final user = result.user;
    if (user != null) await ProfileService.ensure(user);
  }

  static Future<void> signOut() async {
    try {
      await GoogleSignIn.instance.signOut();
    } catch (_) {}
    if (Runtime.firebaseReady) await FirebaseAuth.instance.signOut();
  }
}

class ProfileService {
  static DocumentReference<Map<String, dynamic>> ref(String uid) =>
      FirebaseFirestore.instance.collection('profiles').doc(uid);

  static Future<void> ensure(User user) async {
    final document = ref(user.uid);
    final snapshot = await document.get();
    if (!snapshot.exists) {
      await document.set({
        'displayName': user.displayName ?? 'مستخدم SAWT',
        'photoUrl': user.photoURL ?? '',
        'sawBalance': 0,
        'ownedRoomIds': <String>[],
        'createdAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
      });
    } else {
      await document.update({
        'displayName': user.displayName ?? 'مستخدم SAWT',
        'photoUrl': user.photoURL ?? '',
        'updatedAt': FieldValue.serverTimestamp(),
      });
    }
  }
}

class ApiService {
  static Future<Map<String, dynamic>> post({
    required User user,
    required String path,
    required Map<String, dynamic> body,
  }) async {
    if (!AppConfig.hasApi) throw Exception('لم يتم إعداد خادم SAWT بعد. راجع دليل الإعداد.');
    final idToken = await user.getIdToken();
    final response = await http
        .post(
          Uri.parse('${AppConfig.apiBaseUrl.replaceFirst(RegExp(r'/+$'), '')}/$path'),
          headers: {
            'Authorization': 'Bearer $idToken',
            if (AppConfig.supabasePublishableKey.isNotEmpty) 'apikey': AppConfig.supabasePublishableKey,
            'Content-Type': 'application/json',
          },
          body: jsonEncode(body),
        )
        .timeout(const Duration(seconds: 20));
    Map<String, dynamic> data = {};
    try {
      data = jsonDecode(response.body) as Map<String, dynamic>;
    } catch (_) {}
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(data['error']?.toString() ?? 'تعذر إكمال الطلب (${response.statusCode}).');
    }
    return data;
  }
}

class SawtRoom {
  const SawtRoom({
    required this.id,
    required this.name,
    required this.ownerUid,
    required this.ownerName,
    required this.description,
    required this.backgroundId,
    required this.speakerUids,
    required this.isActive,
    this.isTrial = false,
  });

  final String id;
  final String name;
  final String ownerUid;
  final String ownerName;
  final String description;
  final String backgroundId;
  final List<String> speakerUids;
  final bool isActive;
  final bool isTrial;

  factory SawtRoom.fromDocument(DocumentSnapshot<Map<String, dynamic>> doc) {
    final data = doc.data() ?? {};
    return SawtRoom(
      id: doc.id,
      name: (data['name'] ?? 'غرفة صَوْت').toString(),
      ownerUid: (data['ownerUid'] ?? '').toString(),
      ownerName: (data['ownerName'] ?? 'مضيف الغرفة').toString(),
      description: (data['description'] ?? 'مساحة تجمعنا بالصوت').toString(),
      backgroundId: (data['backgroundId'] ?? 'nebula').toString(),
      speakerUids: (data['speakerUids'] as List<dynamic>? ?? const []).map((e) => e.toString()).toList(),
      isActive: data['isActive'] != false,
      isTrial: data['isTrial'] == true,
    );
  }
}

const demoFounderRoom = SawtRoom(
  id: 'founder-trial',
  name: 'غرفة المؤسس التجريبية',
  ownerUid: 'demo-founder',
  ownerName: 'أنت • مؤسس صَوْت',
  description: 'غرفتك المجانية لاختبار الواجهة والمقاعد والدردشة',
  backgroundId: 'nebula',
  speakerUids: ['demo-founder', 'demo-speaker-1'],
  isActive: true,
);

const demoRooms = <SawtRoom>[
  demoFounderRoom,
  SawtRoom(
    id: 'demo-night',
    name: 'سوالف آخر الليل',
    ownerUid: 'demo-host-1',
    ownerName: 'راعي السهرة',
    description: 'جلسة هادئة وأحاديث جميلة',
    backgroundId: 'nebula',
    speakerUids: ['demo-host-1', 'demo-host-2'],
    isActive: true,
  ),
  SawtRoom(
    id: 'demo-friends',
    name: 'مجلس الأصدقاء',
    ownerUid: 'demo-host-3',
    ownerName: 'أبو الود',
    description: 'ترحيب بالجميع واحترام متبادل',
    backgroundId: 'royal',
    speakerUids: ['demo-host-3'],
    isActive: true,
  ),
  SawtRoom(
    id: 'demo-music',
    name: 'على الموجة',
    ownerUid: 'demo-host-4',
    ownerName: 'نغمة',
    description: 'موسيقى ونقاشات خفيفة',
    backgroundId: 'ocean',
    speakerUids: ['demo-host-4', 'demo-host-5', 'demo-host-6'],
    isActive: true,
  ),
];

class HomeShell extends StatefulWidget {
  const HomeShell({super.key, required this.user, required this.demoMode});

  final User? user;
  final bool demoMode;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _tab = 0;

  @override
  void initState() {
    super.initState();
    final user = widget.user;
    if (user != null && Runtime.firebaseReady) unawaited(_prepareAccount(user));
  }

  Future<void> _prepareAccount(User user) async {
    try {
      await ProfileService.ensure(user);
    } catch (error) {
      debugPrint('SAWT profile setup failed: $error');
    }
    if (!AppConfig.hasApi) return;
    try {
      // Ensures one shared, free, real LiveKit room. This is server-created;
      // it does not charge SAW and never grants the client Firestore write access.
      await ApiService.post(user: user, path: 'ensure-trial-room', body: const {});
    } catch (error) {
      debugPrint('SAWT trial-room setup failed: $error');
    }
  }

  void _openRoom(SawtRoom room) {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => RoomScreen(
        room: room,
        user: widget.user,
        // Only the unauthenticated local preview is simulated. A Firestore
        // room with the same display name/ID is a real LiveKit room.
        demoMode: widget.demoMode,
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      DiscoverPage(user: widget.user, demoMode: widget.demoMode, onOpenRoom: _openRoom),
      MyRoomsPage(user: widget.user, demoMode: widget.demoMode, onOpenRoom: _openRoom),
      const MessagesPage(),
      ProfilePage(user: widget.user, demoMode: widget.demoMode),
    ];
    return Scaffold(
      extendBody: true,
      body: Stack(
        children: [
          const Positioned.fill(child: AmbientBackground()),
          SafeArea(bottom: false, child: IndexedStack(index: _tab, children: pages)),
        ],
      ),
      bottomNavigationBar: _BottomBar(index: _tab, onChanged: (value) => setState(() => _tab = value)),
    );
  }
}

class DiscoverPage extends StatelessWidget {
  const DiscoverPage({super.key, required this.user, required this.demoMode, required this.onOpenRoom});

  final User? user;
  final bool demoMode;
  final ValueChanged<SawtRoom> onOpenRoom;

  @override
  Widget build(BuildContext context) {
    final profileStream = !demoMode && user != null
        ? ProfileService.ref(user!.uid).snapshots()
        : null;
    final roomsStream = !demoMode && Runtime.firebaseReady
        ? FirebaseFirestore.instance.collection('rooms').where('isActive', isEqualTo: true).snapshots()
        : null;

    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: profileStream,
      builder: (context, profileSnapshot) {
        final balance = demoMode
            ? 0
            : ((profileSnapshot.data?.data()?['sawBalance'] as num?)?.toInt() ?? 0);
        return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: roomsStream,
          builder: (context, roomSnapshot) {
            var rooms = demoRooms;
            if (!demoMode) {
              rooms = roomSnapshot.data?.docs
                      .map(SawtRoom.fromDocument)
                      .where((room) => room.isActive)
                      .toList() ??
                  <SawtRoom>[];
            }
            return CustomScrollView(
              physics: const BouncingScrollPhysics(),
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                  sliver: SliverToBoxAdapter(
                    child: _HomeHeader(user: user, demoMode: demoMode, balance: balance),
                  ),
                ),
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(20, 22, 20, 0),
                  sliver: SliverToBoxAdapter(child: _WelcomeHero(
                    trialMode: demoMode,
                    onCreate: () => demoMode
                        ? onOpenRoom(demoFounderRoom)
                        : _openRealTrialRoom(context, onOpenRoom),
                  )),
                ),
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(20, 25, 20, 0),
                  sliver: SliverToBoxAdapter(child: _SectionTitle(title: 'اكتشف عالم صَوْت', subtitle: 'غرف حيّة تنتظرك الآن')),
                ),
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
                  sliver: SliverToBoxAdapter(child: _CategoryRow()),
                ),
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(20, 25, 20, 0),
                  sliver: SliverToBoxAdapter(
                    child: Row(
                      children: [
                        const Expanded(child: _SectionTitle(title: 'غرف نشطة', subtitle: 'اختر مجلسك وشارك الحديث')),
                        Text('${rooms.length} غرف', style: const TextStyle(color: _muted, fontSize: 11)),
                      ],
                    ),
                  ),
                ),
                if (rooms.isEmpty)
                  const SliverPadding(
                    padding: EdgeInsets.all(24),
                    sliver: SliverToBoxAdapter(child: EmptyState(icon: Icons.graphic_eq_rounded, title: 'لا توجد غرف الآن', subtitle: 'كن أول من يمتلك غرفة في صَوْت.')),
                  )
                else
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(20, 14, 20, 120),
                    sliver: SliverList.separated(
                      itemCount: rooms.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 13),
                      itemBuilder: (context, index) => RoomCard(
                        room: rooms[index],
                        onTap: () => onOpenRoom(rooms[index]),
                      ),
                    ),
                  ),
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _openRealTrialRoom(
    BuildContext context,
    ValueChanged<SawtRoom> onOpenRoom,
  ) async {
    final currentUser = user;
    if (currentUser == null || !Runtime.firebaseReady) {
      _toast(context, 'سجّل الدخول أو ابدأ التجربة الصوتية كضيف أولاً.');
      return;
    }
    try {
      final result = await ApiService.post(
        user: currentUser,
        path: 'ensure-trial-room',
        body: const {},
      );
      final roomId = result['roomId']?.toString();
      if (roomId == null || roomId.isEmpty) {
        throw Exception('لم يرجع الخادم معرّف غرفة التجربة.');
      }
      final roomDoc = await FirebaseFirestore.instance.collection('rooms').doc(roomId).get();
      if (!roomDoc.exists) throw Exception('لم يتم تجهيز غرفة التجربة في Firestore بعد.');
      onOpenRoom(SawtRoom.fromDocument(roomDoc));
    } catch (error) {
      _toast(context, error.toString().replaceFirst('Exception: ', ''));
    }
  }

  Future<void> _showCreateRoom(BuildContext context, int balance) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: _panel,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(30))),
      builder: (_) => CreateRoomSheet(user: user, demoMode: demoMode, balance: balance),
    );
  }
}

class _HomeHeader extends StatelessWidget {
  const _HomeHeader({required this.user, required this.demoMode, required this.balance});
  final User? user;
  final bool demoMode;
  final int balance;

  @override
  Widget build(BuildContext context) {
    final name = demoMode ? 'مؤسس صَوْت' : (user?.displayName?.split(' ').first ?? 'صديقنا');
    return Row(
      children: [
        Container(
          width: 46,
          height: 46,
          padding: const EdgeInsets.all(1.5),
          decoration: const BoxDecoration(shape: BoxShape.circle, gradient: LinearGradient(colors: [_purple, _blue, _pink])),
          child: CircleAvatar(
            backgroundColor: _panel,
            backgroundImage: user?.photoURL != null ? NetworkImage(user!.photoURL!) : null,
            child: user?.photoURL == null ? const Icon(Icons.person_rounded, color: _text) : null,
          ),
        ),
        const SizedBox(width: 11),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('أهلاً بك في', style: TextStyle(color: _muted, fontSize: 11, height: 1.4)),
              Text(name, style: const TextStyle(color: _text, fontSize: 17, fontWeight: FontWeight.w800)),
            ],
          ),
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          decoration: BoxDecoration(
            color: const Color(0xFF201D36),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: _gold.withValues(alpha: .22)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.toll_rounded, color: _gold, size: 19),
              const SizedBox(width: 7),
              Text(_format(balance), style: const TextStyle(color: _text, fontSize: 13, fontWeight: FontWeight.w800)),
              const SizedBox(width: 4),
              const Text('SAW', style: TextStyle(color: _gold, fontSize: 10, fontWeight: FontWeight.w900)),
            ],
          ),
        ),
        const SizedBox(width: 8),
        _RoundIconButton(icon: Icons.notifications_none_rounded, onTap: () => _toast(context, 'الإشعارات ستتوفر قريباً')),
      ],
    );
  }
}

class _WelcomeHero extends StatelessWidget {
  const _WelcomeHero({required this.onCreate, this.trialMode = false});
  final VoidCallback onCreate;
  final bool trialMode;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 190,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(27),
        gradient: const LinearGradient(
          begin: Alignment.topRight,
          end: Alignment.bottomLeft,
          colors: [Color(0xFF4A2C94), Color(0xFF28235F), Color(0xFF151E45)],
        ),
        boxShadow: [BoxShadow(color: _purple.withValues(alpha: .18), blurRadius: 32, offset: const Offset(0, 15))],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(27),
        child: Stack(
          children: [
            Positioned.fill(child: CustomPaint(painter: StarPainter(seed: 7, density: 38))),
            Positioned(left: -28, top: -48, child: _GlowOrb(size: 175, color: _blue.withValues(alpha: .24))),
            Positioned(left: 35, bottom: -84, child: _GlowOrb(size: 180, color: _pink.withValues(alpha: .18))),
            Positioned(
              left: 18,
              bottom: 15,
              child: Icon(Icons.graphic_eq_rounded, size: 112, color: Colors.white.withValues(alpha: .08)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 20, 22, 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(color: Colors.white.withValues(alpha: .12), borderRadius: BorderRadius.circular(30)),
                    child: const Row(mainAxisSize: MainAxisSize.min, children: [Icon(Icons.auto_awesome_rounded, color: _gold, size: 13), SizedBox(width: 5), Text('مساحتك للصوت واللقاء', style: TextStyle(fontSize: 10, color: Colors.white))]),
                  ),
                  const Spacer(),
                  const Text('الصوت يجمعنا', style: TextStyle(fontSize: 23, fontWeight: FontWeight.w900, color: Colors.white)),
                  const SizedBox(height: 3),
                  Text(trialMode ? 'ادخل غرفة المؤسس مجاناً وجرّب واجهة صَوْت' : 'اكتشف مجالس جديدة واصنع لحظات لا تُنسى', style: TextStyle(fontSize: 10.5, color: Colors.white.withValues(alpha: .78))),
                  const SizedBox(height: 13),
                  GestureDetector(
                    onTap: onCreate,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 9),
                      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(13)),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [Text(trialMode ? 'ابدأ التجربة المجانية' : 'امتلك غرفتك', style: const TextStyle(color: Color(0xFF302263), fontSize: 11, fontWeight: FontWeight.w900)), const SizedBox(width: 5), const Icon(Icons.arrow_back_rounded, color: Color(0xFF302263), size: 15)]),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CategoryRow extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    const categories = [
      (Icons.forum_rounded, 'سوالف', _purple),
      (Icons.music_note_rounded, 'موسيقى', _pink),
      (Icons.people_alt_rounded, 'أصدقاء', _blue),
      (Icons.nightlight_rounded, 'سهرات', _gold),
    ];
    return SizedBox(
      height: 76,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        itemCount: categories.length,
        separatorBuilder: (_, __) => const SizedBox(width: 11),
        itemBuilder: (context, index) {
          final item = categories[index];
          return Container(
            width: 76,
            decoration: BoxDecoration(color: _panel.withValues(alpha: .92), borderRadius: BorderRadius.circular(18), border: Border.all(color: Colors.white.withValues(alpha: .05))),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(item.$1, color: item.$3, size: 23),
              const SizedBox(height: 5),
              Text(item.$2, style: const TextStyle(color: _muted, fontSize: 10, fontWeight: FontWeight.w700)),
            ]),
          );
        },
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({required this.title, required this.subtitle});
  final String title;
  final String subtitle;
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Text(title, style: const TextStyle(color: _text, fontSize: 16, fontWeight: FontWeight.w900)),
    const SizedBox(height: 2),
    Text(subtitle, style: const TextStyle(color: _muted, fontSize: 10.5)),
  ]);
}

class RoomCard extends StatelessWidget {
  const RoomCard({super.key, required this.room, required this.onTap});
  final SawtRoom room;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final style = RoomStyle.of(room.backgroundId);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(23),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(13),
          decoration: BoxDecoration(color: _panel.withValues(alpha: .94), borderRadius: BorderRadius.circular(23), border: Border.all(color: Colors.white.withValues(alpha: .055))),
          child: Row(
            children: [
              Container(
                width: 82,
                height: 82,
                decoration: BoxDecoration(borderRadius: BorderRadius.circular(18), boxShadow: [BoxShadow(color: style.colors.first.withValues(alpha: .22), blurRadius: 14)]),
                child: ClipRRect(borderRadius: BorderRadius.circular(18), child: Stack(fit: StackFit.expand, children: [
                  Image.asset(style.assetPath, fit: BoxFit.cover),
                  DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.black.withValues(alpha: .08), style.colors.last.withValues(alpha: .52)]))),
                  CustomPaint(painter: StarPainter(seed: room.id.hashCode, density: 10)),
                  Center(child: Icon(style.icon, color: Colors.white.withValues(alpha: .9), size: 27)),
                  Positioned(left: 7, bottom: 6, child: Container(width: 6, height: 6, decoration: const BoxDecoration(color: Color(0xFF69E6B5), shape: BoxShape.circle))),
                ])),
              ),
              const SizedBox(width: 13),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Expanded(child: Text(room.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: _text, fontSize: 13, fontWeight: FontWeight.w900))),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                      decoration: BoxDecoration(
                        color: room.id == 'founder-trial' ? const Color(0xFF3C2D57) : const Color(0xFF273047),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        room.id == 'founder-trial' ? 'تجربة مجانية' : 'استعراض',
                        style: TextStyle(
                          color: room.id == 'founder-trial' ? const Color(0xFFE4C5FF) : const Color(0xFFB9C6E8),
                          fontSize: 9,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ]),
                  const SizedBox(height: 4),
                  Text(room.description, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: _muted, fontSize: 10)),
                  const SizedBox(height: 10),
                  Row(children: [
                    const Icon(Icons.person_outline_rounded, color: _muted, size: 14),
                    const SizedBox(width: 3),
                    Text('${room.speakerUids.length}/5 متحدثين', style: const TextStyle(color: _muted, fontSize: 9.5)),
                    const SizedBox(width: 10),
                    const Icon(Icons.headphones_rounded, color: _muted, size: 14),
                    const SizedBox(width: 3),
                    const Text('حتى 90 مستمعاً', style: TextStyle(color: _muted, fontSize: 9.5)),
                  ]),
                  const SizedBox(height: 4),
                  Text('بواسطة ${room.ownerName}', style: const TextStyle(color: Color(0xFFB7A7F7), fontSize: 9.5, fontWeight: FontWeight.w700)),
                ]),
              ),
              const SizedBox(width: 5),
              const Icon(Icons.chevron_left_rounded, color: _muted, size: 22),
            ],
          ),
        ),
      ),
    );
  }
}

class CreateRoomSheet extends StatefulWidget {
  const CreateRoomSheet({super.key, required this.user, required this.demoMode, required this.balance});
  final User? user;
  final bool demoMode;
  final int balance;

  @override
  State<CreateRoomSheet> createState() => _CreateRoomSheetState();
}

class _CreateRoomSheetState extends State<CreateRoomSheet> {
  final _name = TextEditingController();
  final _description = TextEditingController();
  String _background = 'nebula';
  bool _loading = false;

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    super.dispose();
  }

  Future<void> _purchase() async {
    final name = _name.text.trim();
    if (name.length < 3) {
      _toast(context, 'اكتب اسماً من 3 أحرف على الأقل');
      return;
    }
    if (widget.demoMode || widget.user == null) {
      _toast(context, 'هذه معاينة للتصميم. سجّل الدخول لتفعيل شراء الغرف.');
      return;
    }
    setState(() => _loading = true);
    try {
      final result = await ApiService.post(
        user: widget.user!,
        path: 'purchase-room',
        body: {'name': name, 'description': _description.text.trim(), 'backgroundId': _background},
      );
      if (!mounted) return;
      Navigator.pop(context);
      _toast(context, 'تم إنشاء غرفتك بنجاح 🎉');
      debugPrint('SAWT room created: ${result['roomId']}');
    } catch (error) {
      if (mounted) _toast(context, error.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 15, 20, 24 + bottom),
      child: SingleChildScrollView(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Center(child: Container(width: 42, height: 4, decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(9)))),
        const SizedBox(height: 22),
        const Text('امتلك غرفتك في صَوْت', style: TextStyle(color: _text, fontSize: 19, fontWeight: FontWeight.w900)),
        const SizedBox(height: 5),
        const Text('غرفة باسمك وخلفيتك، وإدارتك الخاصة.', style: TextStyle(color: _muted, fontSize: 11)),
        const SizedBox(height: 17),
        _DarkTextField(controller: _name, label: 'اسم الغرفة', hint: 'مثلاً: مجلس السعادة', icon: Icons.meeting_room_rounded),
        const SizedBox(height: 11),
        _DarkTextField(controller: _description, label: 'وصف قصير', hint: 'عن ماذا تتحدث غرفتك؟', icon: Icons.edit_note_rounded, maxLines: 2),
        const SizedBox(height: 16),
        const Text('اختر أجواء الغرفة', style: TextStyle(color: _text, fontSize: 12, fontWeight: FontWeight.w800)),
        const SizedBox(height: 10),
        Wrap(spacing: 9, runSpacing: 9, children: RoomStyle.all.map((style) {
          final selected = _background == style.id;
          return GestureDetector(
            onTap: () => setState(() => _background = style.id),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              width: 72,
              height: 62,
              decoration: BoxDecoration(borderRadius: BorderRadius.circular(15), border: Border.all(color: selected ? Colors.white : Colors.white12, width: selected ? 2 : 1)),
              child: ClipRRect(borderRadius: BorderRadius.circular(14), child: Stack(fit: StackFit.expand, children: [
                Image.asset(style.assetPath, fit: BoxFit.cover),
                DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.black.withValues(alpha: .05), Colors.black.withValues(alpha: .48)]))),
                Center(child: Icon(style.icon, color: Colors.white, size: 23)),
                if (selected) const Positioned(top: 4, left: 4, child: Icon(Icons.check_circle_rounded, color: Colors.white, size: 15)),
              ])),
            ),
          );
        }).toList()),
        const SizedBox(height: 18),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(color: const Color(0xFF26213C), borderRadius: BorderRadius.circular(17), border: Border.all(color: _gold.withValues(alpha: .22))),
          child: Row(children: [
            const Icon(Icons.toll_rounded, color: _gold, size: 24),
            const SizedBox(width: 10),
            const Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text('سعر امتلاك الغرفة', style: TextStyle(color: _muted, fontSize: 10)), Text('7,000 SAW', style: TextStyle(color: _gold, fontSize: 17, fontWeight: FontWeight.w900))])),
            Text('رصيدك ${_format(widget.balance)}', style: const TextStyle(color: _text, fontSize: 10, fontWeight: FontWeight.w700)),
          ]),
        ),
        const SizedBox(height: 15),
        _GradientButton(label: _loading ? 'جارٍ إتمام الشراء...' : 'شراء الغرفة — 7,000 SAW', icon: Icons.lock_open_rounded, onTap: _loading ? null : _purchase),
        const SizedBox(height: 7),
        const Center(child: Text('الخصم والتحقق يتمان من الخادم بشكل آمن.', style: TextStyle(color: _muted, fontSize: 9))),
      ])),
    );
  }
}

class _DarkTextField extends StatelessWidget {
  const _DarkTextField({required this.controller, required this.label, required this.hint, required this.icon, this.maxLines = 1});
  final TextEditingController controller;
  final String label;
  final String hint;
  final IconData icon;
  final int maxLines;
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Text(label, style: const TextStyle(color: _muted, fontSize: 10, fontWeight: FontWeight.w700)),
    const SizedBox(height: 6),
    TextField(
      controller: controller,
      maxLines: maxLines,
      style: const TextStyle(color: _text, fontSize: 12),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: const TextStyle(color: Color(0xFF6F7391), fontSize: 11),
        prefixIcon: Icon(icon, size: 18, color: _muted),
        filled: true,
        fillColor: _bg,
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(15), borderSide: BorderSide.none),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(15), borderSide: BorderSide(color: Colors.white.withValues(alpha: .06))),
        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(15), borderSide: const BorderSide(color: _purple)),
      ),
    ),
  ]);
}

class MyRoomsPage extends StatelessWidget {
  const MyRoomsPage({super.key, required this.user, required this.demoMode, required this.onOpenRoom});
  final User? user;
  final bool demoMode;
  final ValueChanged<SawtRoom> onOpenRoom;

  @override
  Widget build(BuildContext context) {
    if (demoMode || user == null) {
      return _PageScaffold(
        title: 'غرفي',
        subtitle: 'تجربتك الخاصة في صَوْت',
        child: Column(children: [
          Container(
            width: double.infinity,
            margin: const EdgeInsets.only(bottom: 14),
            padding: const EdgeInsets.all(15),
            decoration: BoxDecoration(
              color: _purple.withValues(alpha: .12),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: _purple.withValues(alpha: .22)),
            ),
            child: const Row(children: [
              Icon(Icons.verified_user_rounded, color: Color(0xFFC2AEFF)),
              SizedBox(width: 10),
              Expanded(child: Text('هذه غرفة تجريبية مجانية على جهازك، ولا تخصم أي عملات SAW.', style: TextStyle(color: _text, fontSize: 10, height: 1.6))),
            ]),
          ),
          RoomCard(room: demoFounderRoom, onTap: () => onOpenRoom(demoFounderRoom)),
        ]),
      );
    }
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      // isActive is included because Firestore security rules only allow reads
      // of active rooms. Owner filtering is done locally to avoid a composite index.
      stream: FirebaseFirestore.instance.collection('rooms').where('isActive', isEqualTo: true).snapshots(),
      builder: (context, snapshot) {
        final rooms = (snapshot.data?.docs.map(SawtRoom.fromDocument).toList() ?? [])
            .where((room) => room.ownerUid == user!.uid)
            .toList();
        return _PageScaffold(
          title: 'غرفي',
          subtitle: 'مجالسك التي تديرها وتعتني بها',
          child: Column(children: [
            if (rooms.isEmpty)
              const EmptyState(icon: Icons.meeting_room_outlined, title: 'جارٍ تجهيز غرفتك المجانية', subtitle: 'ستظهر هنا بعد اتصال التطبيق بالخادم.'),
            ...rooms.map((room) => Padding(padding: const EdgeInsets.only(bottom: 12, top: 12), child: RoomCard(room: room, onTap: () => onOpenRoom(room)))),
          ]),
        );
      },
    );
  }
}

class MessagesPage extends StatelessWidget {
  const MessagesPage({super.key});
  @override
  Widget build(BuildContext context) => const _SimplePage(
    title: 'الرسائل',
    subtitle: 'تواصل خاص مع أصدقائك في صَوْت.',
    icon: Icons.forum_outlined,
    message: 'المحادثات الخاصة ستكون ضمن التحديث القادم. نركز الآن على الغرف الصوتية.',
  );
}

class ProfilePage extends StatelessWidget {
  const ProfilePage({super.key, required this.user, required this.demoMode});
  final User? user;
  final bool demoMode;

  @override
  Widget build(BuildContext context) {
    final name = demoMode ? 'مؤسس صَوْت' : (user?.displayName ?? 'مستخدم صَوْت');
    final profile = user != null && !demoMode ? ProfileService.ref(user!.uid).snapshots() : null;
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: profile,
      builder: (context, snapshot) {
        final balance = demoMode ? 0 : ((snapshot.data?.data()?['sawBalance'] as num?)?.toInt() ?? 0);
        return _PageScaffold(
          title: 'حسابي',
          subtitle: 'هويتك ومساحتك في صَوْت',
          child: Column(children: [
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(22),
              decoration: BoxDecoration(borderRadius: BorderRadius.circular(25), gradient: const LinearGradient(colors: [Color(0xFF30245D), Color(0xFF172442)])),
              child: Column(children: [
                CircleAvatar(radius: 37, backgroundColor: Colors.white12, backgroundImage: user?.photoURL != null ? NetworkImage(user!.photoURL!) : null, child: user?.photoURL == null ? const Icon(Icons.person_rounded, size: 40, color: Colors.white) : null),
                const SizedBox(height: 12),
                Text(name, style: const TextStyle(color: _text, fontSize: 17, fontWeight: FontWeight.w900)),
                const SizedBox(height: 3),
                Text(demoMode ? 'غرفة تجربة مجانية' : (user?.email ?? 'عضو في صَوْت'), style: const TextStyle(color: _muted, fontSize: 10)),
                const SizedBox(height: 17),
                Container(padding: const EdgeInsets.symmetric(horizontal: 17, vertical: 11), decoration: BoxDecoration(color: Colors.black.withValues(alpha: .18), borderRadius: BorderRadius.circular(15)), child: Row(mainAxisSize: MainAxisSize.min, children: [const Icon(Icons.toll_rounded, color: _gold, size: 20), const SizedBox(width: 8), Text('${_format(balance)} SAW', style: const TextStyle(color: _gold, fontWeight: FontWeight.w900, fontSize: 15))])),
              ]),
            ),
            const SizedBox(height: 16),
            _ProfileAction(icon: Icons.shield_outlined, title: 'الخصوصية والأمان', subtitle: 'حماية حسابك ومعلوماتك', onTap: () => _toast(context, 'إعدادات الخصوصية قيد التطوير')),
            _ProfileAction(icon: Icons.help_outline_rounded, title: 'المساعدة والدعم', subtitle: 'نحن هنا لمساعدتك', onTap: () => _toast(context, 'سيتم إضافة مركز المساعدة')),
            _ProfileAction(icon: Icons.info_outline_rounded, title: 'عن صَوْت', subtitle: 'SAWT — الصوت يجمعنا', onTap: () => showAboutDialog(context: context, applicationName: 'SAWT', applicationVersion: '0.1.1', applicationIcon: Image.asset('assets/sawt_icon.png', width: 48))),
            if (!demoMode) _ProfileAction(icon: Icons.logout_rounded, title: 'تسجيل الخروج', subtitle: 'الخروج من حسابك', danger: true, onTap: () async { await GoogleAuthService.signOut(); }),
          ]),
        );
      },
    );
  }
}

class _ProfileAction extends StatelessWidget {
  const _ProfileAction({required this.icon, required this.title, required this.subtitle, required this.onTap, this.danger = false});
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final bool danger;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Material(color: _panel, borderRadius: BorderRadius.circular(17), child: InkWell(borderRadius: BorderRadius.circular(17), onTap: onTap, child: Padding(padding: const EdgeInsets.all(14), child: Row(children: [
      Container(width: 39, height: 39, decoration: BoxDecoration(color: (danger ? const Color(0xFFFF647C) : _purple).withValues(alpha: .13), borderRadius: BorderRadius.circular(13)), child: Icon(icon, color: danger ? const Color(0xFFFF647C) : _purple, size: 19)),
      const SizedBox(width: 12),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(title, style: TextStyle(color: danger ? const Color(0xFFFF8294) : _text, fontWeight: FontWeight.w800, fontSize: 11)), const SizedBox(height: 2), Text(subtitle, style: const TextStyle(color: _muted, fontSize: 9))])),
      const Icon(Icons.chevron_left_rounded, color: _muted, size: 19),
    ])))),
  );
}

class RoomScreen extends StatefulWidget {
  const RoomScreen({super.key, required this.room, required this.user, required this.demoMode});
  final SawtRoom room;
  final User? user;
  final bool demoMode;
  @override
  State<RoomScreen> createState() => _RoomScreenState();
}

class _RoomScreenState extends State<RoomScreen> {
  Room? _voiceRoom;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _roomSub;
  bool _connecting = false;
  bool _connected = false;
  bool _micEnabled = false;
  bool _isSpeaker = false;
  bool _handRaised = false;
  bool _demoRequestPending = false;
  String? _voiceError;
  final _messageController = TextEditingController();
  List<String> _speakerUids = [];
  final List<Map<String, String>> _localDemoMessages = [
    {'name': 'مضيف التجربة', 'text': 'أهلاً بك في غرفتك المجانية! جرّب المقاعد والدردشة وأزرار الغرفة ✨'},
    {'name': 'صديق صَوْت', 'text': 'الخلفية جميلة! 💜'},
  ];

  bool get _isFounderTrial => widget.demoMode && widget.room.id == 'founder-trial';

  @override
  void initState() {
    super.initState();
    _speakerUids = widget.room.speakerUids;
    _isSpeaker = _isFounderTrial || (widget.user != null && _speakerUids.contains(widget.user!.uid));
    if (!widget.demoMode && Runtime.firebaseReady) {
      _roomSub = FirebaseFirestore.instance.collection('rooms').doc(widget.room.id).snapshots().listen(_handleRoomDocument);
      if (AppConfig.hasApi) {
        unawaited(_connectVoice());
      } else {
        _voiceError = 'اربط خادم LiveKit لتفعيل الصوت الحقيقي.';
      }
    }
  }

  void _handleRoomDocument(DocumentSnapshot<Map<String, dynamic>> doc) {
    final data = doc.data();
    if (data == null) return;
    final speakers = (data['speakerUids'] as List<dynamic>? ?? const []).map((e) => e.toString()).toList();
    final nextSpeaker = widget.user != null && speakers.contains(widget.user!.uid);
    final wasSpeaker = _isSpeaker;
    if (mounted) setState(() { _speakerUids = speakers; _isSpeaker = nextSpeaker; });
    if (!wasSpeaker && nextSpeaker && _voiceRoom != null) {
      unawaited(_reconnectVoice());
    }
  }

  Future<void> _connectVoice() async {
    if (widget.user == null || !Runtime.firebaseReady || !AppConfig.hasApi || _connecting || _connected) return;
    setState(() { _connecting = true; _voiceError = null; });
    Room? nextRoom;
    try {
      final credentials = await ApiService.post(user: widget.user!, path: 'token', body: {'roomId': widget.room.id});
      nextRoom = Room(roomOptions: const RoomOptions(adaptiveStream: true, dynacast: true));
      nextRoom.addListener(_onVoiceChanged);
      await nextRoom.connect(credentials['url'] as String, credentials['token'] as String);
      await nextRoom.localParticipant?.setMicrophoneEnabled(false);
      if (!mounted) { await nextRoom.disconnect(); await nextRoom.dispose(); return; }
      setState(() { _voiceRoom = nextRoom; _connected = true; _connecting = false; });
    } catch (error) {
      if (nextRoom != null) { nextRoom.removeListener(_onVoiceChanged); try { await nextRoom.disconnect(); } catch (_) {} await nextRoom.dispose(); }
      if (mounted) setState(() { _connecting = false; _voiceError = error.toString().replaceFirst('Exception: ', ''); });
    }
  }

  Future<void> _reconnectVoice() async {
    final current = _voiceRoom;
    if (current != null) { current.removeListener(_onVoiceChanged); await current.disconnect(); await current.dispose(); }
    if (mounted) setState(() { _voiceRoom = null; _connected = false; _micEnabled = false; });
    await _connectVoice();
  }

  void _onVoiceChanged() { if (mounted) setState(() {}); }

  Future<void> _toggleMic() async {
    if (_isFounderTrial) {
      if (!_isSpeaker) { _toast(context, 'جرّب طلب المايك أولاً.'); return; }
      setState(() => _micEnabled = !_micEnabled);
      _toast(context, _micEnabled
          ? 'تم تفعيل حالة المايك التجريبية. لا يوجد بث صوتي في وضع المعاينة.'
          : 'تم كتم حالة المايك التجريبية.');
      return;
    }
    final local = _voiceRoom?.localParticipant;
    if (!_isSpeaker) { _toast(context, 'ارفع يدك وانتظر موافقة مشرف الغرفة.'); return; }
    if (local == null) { _toast(context, 'اتصال الصوت غير جاهز.'); return; }
    try {
      final next = !_micEnabled;
      if (next) {
        final permission = await Permission.microphone.request();
        if (!permission.isGranted) {
          _toast(context, 'اسمح للتطبيق باستخدام الميكروفون من إعدادات الهاتف.');
          return;
        }
      }
      await local.setMicrophoneEnabled(next);
      if (mounted) setState(() => _micEnabled = next);
    } catch (error) {
      _toast(context, 'تعذر تشغيل المايك: $error');
    }
  }

  Future<void> _raiseHand() async {
    if (_isFounderTrial) {
      if (_isSpeaker) { _toast(context, 'أنت حالياً على منصة المتحدثين في تجربة المؤسس.'); return; }
      setState(() => _handRaised = true);
      _toast(context, 'تم إرسال طلب مايك تجريبي إلى مالك الغرفة.');
      return;
    }
    if (widget.demoMode || widget.user == null) { _toast(context, 'طلب المايك متاح بعد تسجيل الدخول.'); return; }
    if (_handRaised) { _toast(context, 'طلبك قيد الانتظار.'); return; }
    try {
      await FirebaseFirestore.instance.collection('rooms').doc(widget.room.id).collection('requests').doc(widget.user!.uid).set({
        'uid': widget.user!.uid,
        'name': widget.user!.displayName ?? 'مستخدم',
        'status': 'pending',
        'createdAt': FieldValue.serverTimestamp(),
      });
      if (mounted) setState(() => _handRaised = true);
      _toast(context, 'تم رفع يدك. انتظر موافقة المشرف.');
    } catch (error) { _toast(context, 'تعذر إرسال الطلب: $error'); }
  }

  Future<void> _releaseSpeakerSeat() async {
    if (_isFounderTrial || !_isSpeaker || widget.user == null || widget.user!.uid == widget.room.ownerUid || !AppConfig.hasApi) return;
    try {
      await ApiService.post(user: widget.user!, path: 'release-speaker', body: {'roomId': widget.room.id});
    } catch (_) {}
  }

  Future<void> _leaveRoom() async {
    await _releaseSpeakerSeat();
    if (mounted) {
      setState(() => _isSpeaker = false);
      Navigator.pop(context);
    }
  }

  Future<void> _sendMessage() async {
    final text = _messageController.text.trim();
    if (text.isEmpty) return;
    if (widget.demoMode || widget.user == null) {
      if (_isFounderTrial) {
        setState(() => _localDemoMessages.add({'name': 'أنت', 'text': text}));
        _messageController.clear();
      } else {
        _toast(context, 'المراسلة المحلية متاحة في غرفة المؤسس التجريبية.');
      }
      return;
    }
    _messageController.clear();
    try {
      await FirebaseFirestore.instance.collection('rooms').doc(widget.room.id).collection('messages').add({
        'uid': widget.user!.uid,
        'name': widget.user!.displayName ?? 'مستخدم',
        'text': text,
        'createdAt': FieldValue.serverTimestamp(),
      });
    } catch (error) { _toast(context, 'تعذر إرسال الرسالة: $error'); }
  }

  Future<void> _approve(String uid) async {
    if (widget.user == null) return;
    try {
      await ApiService.post(user: widget.user!, path: 'approve-speaker', body: {'roomId': widget.room.id, 'targetUid': uid});
      _toast(context, 'تمت الموافقة على المتحدث.');
    } catch (error) { _toast(context, error.toString().replaceFirst('Exception: ', '')); }
  }

  void _simulateGuestRequest() {
    if (!_isFounderTrial) return;
    if (_demoRequestPending) {
      unawaited(_showRequests());
      return;
    }
    setState(() => _demoRequestPending = true);
    _toast(context, 'وصل طلب مايك افتراضي من مستمع للتجربة.');
    unawaited(_showRequests());
  }

  Future<void> _showRequests() async {
    if (_isFounderTrial) {
      await showModalBottomSheet<void>(
        context: context,
        backgroundColor: _panel,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(26))),
        builder: (sheetContext) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('طلبات التحدث التجريبية', style: TextStyle(color: _text, fontWeight: FontWeight.w900, fontSize: 17)),
              const SizedBox(height: 6),
              const Text('اختبر موافقة مالك الغرفة دون اتصال بخادم أو خصم عملات.', style: TextStyle(color: _muted, fontSize: 10)),
              const SizedBox(height: 16),
              if (!_demoRequestPending)
                const EmptyState(icon: Icons.pan_tool_alt_rounded, title: 'لا توجد طلبات حالياً', subtitle: 'اضغط زر الطلب التجريبي في رأس الغرفة لإضافة طلب وهمي.')
              else
                Container(
                  padding: const EdgeInsets.all(13),
                  decoration: BoxDecoration(color: _panel2, borderRadius: BorderRadius.circular(16)),
                  child: Row(children: [
                    const CircleAvatar(backgroundColor: Color(0xFF28365A), child: Icon(Icons.person_rounded, color: _blue)),
                    const SizedBox(width: 10),
                    const Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('مستمع تجريبي', style: TextStyle(color: _text, fontSize: 12, fontWeight: FontWeight.w800)),
                      Text('يرغب في الانضمام إلى منصة المتحدثين', style: TextStyle(color: _muted, fontSize: 9)),
                    ])),
                    TextButton(
                      onPressed: () {
                        if (_speakerUids.length >= 5) { _toast(context, 'اكتملت المقاعد الخمسة.'); return; }
                        setState(() {
                          _speakerUids = [..._speakerUids, 'demo-guest-approved'];
                          _demoRequestPending = false;
                        });
                        Navigator.pop(sheetContext);
                        _toast(context, 'تم قبول الطلب التجريبي وإضافة مقعد متحدث.');
                      },
                      child: const Text('موافقة'),
                    ),
                  ]),
                ),
              const SizedBox(height: 10),
            ]),
          ),
        ),
      );
      return;
    }
    if (widget.user == null) return;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: _panel,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(26))),
      builder: (sheetContext) => SafeArea(child: SizedBox(height: 430, child: Padding(padding: const EdgeInsets.all(20), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('طلبات التحدث', style: TextStyle(color: _text, fontWeight: FontWeight.w900, fontSize: 17)),
        const SizedBox(height: 5),
        const Text('اختر من تمنحه مقعداً ضمن الخمسة متحدثين.', style: TextStyle(color: _muted, fontSize: 10)),
        const SizedBox(height: 14),
        Expanded(child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: FirebaseFirestore.instance.collection('rooms').doc(widget.room.id).collection('requests').where('status', isEqualTo: 'pending').snapshots(),
          builder: (context, snapshot) {
            final docs = snapshot.data?.docs ?? [];
            if (docs.isEmpty) return const EmptyState(icon: Icons.pan_tool_alt_rounded, title: 'لا توجد طلبات', subtitle: 'ستظهر طلبات رفع اليد هنا.');
            return ListView.separated(itemCount: docs.length, separatorBuilder: (_, __) => const Divider(color: Colors.white10), itemBuilder: (context, index) {
              final data = docs[index].data();
              return Row(children: [
                const CircleAvatar(backgroundColor: _panel2, child: Icon(Icons.person_rounded, color: _purple)),
                const SizedBox(width: 10),
                Expanded(child: Text((data['name'] ?? 'مستخدم').toString(), style: const TextStyle(color: _text, fontWeight: FontWeight.w700, fontSize: 12))),
                TextButton(onPressed: () { Navigator.pop(sheetContext); _approve(docs[index].id); }, child: const Text('موافقة')),
              ]);
            });
          },
        )),
      ])))),
    );
  }

  @override
  void dispose() {
    _roomSub?.cancel();
    _messageController.dispose();
    final room = _voiceRoom;
    if (_isSpeaker) unawaited(_releaseSpeakerSeat());
    if (room != null) { room.removeListener(_onVoiceChanged); unawaited(room.disconnect()); unawaited(room.dispose().then<void>((_) {})); }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final style = RoomStyle.of(widget.room.backgroundId);
    final remoteListeners = _voiceRoom?.remoteParticipants.values
            .where((participant) => !participant.permissions.canPublish)
            .length ?? 0;
    final audience = (remoteListeners + (_connected && !_isSpeaker ? 1 : 0)).clamp(0, 90);
    return Scaffold(
      backgroundColor: _bg,
      body: Stack(children: [
        Positioned.fill(child: Image.asset(style.assetPath, fit: BoxFit.cover)),
        Positioned.fill(child: DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.black.withValues(alpha: .62), style.colors.last.withValues(alpha: .35), _bg.withValues(alpha: .91)])))),
        const Positioned.fill(child: CustomPaint(painter: StarPainter(seed: 45, density: 65))),
        Positioned(left: -80, top: 110, child: _GlowOrb(size: 200, color: _blue.withValues(alpha: .18))),
        Positioned(right: -80, bottom: 120, child: _GlowOrb(size: 230, color: _purple.withValues(alpha: .19))),
        SafeArea(child: Column(children: [
          Padding(padding: const EdgeInsets.fromLTRB(15, 8, 15, 4), child: Row(children: [
            _RoundIconButton(icon: Icons.arrow_forward_rounded, onTap: () => Navigator.pop(context)),
            const SizedBox(width: 10),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(widget.room.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w900)),
              Text('بواسطة ${widget.room.ownerName}', style: TextStyle(color: Colors.white.withValues(alpha: .68), fontSize: 9)),
            ])),
            _RoomTag(icon: Icons.circle, text: _isFounderTrial ? 'تجربة مجانية' : (_connecting ? 'يتصل' : (_connected ? 'مباشر' : 'معاينة')), color: _connected ? const Color(0xFF64E0AD) : _gold),
            const SizedBox(width: 7),
            if (_isFounderTrial) ...[
              _RoundIconButton(icon: Icons.pan_tool_alt_rounded, onTap: _simulateGuestRequest),
              const SizedBox(width: 7),
            ],
            _RoundIconButton(icon: Icons.more_horiz_rounded, onTap: () => _toast(context, _isFounderTrial ? 'هذه غرفة اختبار محلية مجانية.' : 'المزيد من خيارات الغرفة قريباً')),
          ])),
          Padding(padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8), child: Row(children: [
            const Icon(Icons.headphones_rounded, color: Colors.white70, size: 15),
            const SizedBox(width: 5),
            Text(_isFounderTrial ? '3 مستمعين تجريبيين' : '$audience / 90 مستمعاً', style: const TextStyle(color: Colors.white70, fontSize: 10, fontWeight: FontWeight.w700)),
            const Spacer(),
            Text('${_speakerUids.length.clamp(0, 5)} / 5 متحدثين', style: const TextStyle(color: Colors.white70, fontSize: 10, fontWeight: FontWeight.w700)),
          ])),
          if (_isFounderTrial)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 2, 20, 5),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                decoration: BoxDecoration(color: Colors.black.withValues(alpha: .32), borderRadius: BorderRadius.circular(12), border: Border.all(color: Colors.white.withValues(alpha: .13))),
                child: const Row(children: [
                  Icon(Icons.science_outlined, color: _gold, size: 15),
                  SizedBox(width: 7),
                  Expanded(child: Text('وضع تجربة مجاني على جهازك — الصوت هنا محاكاة وليس بثاً مباشراً.', style: TextStyle(color: Colors.white70, fontSize: 9, height: 1.4))),
                ]),
              ),
            ),
          const SizedBox(height: 4),
          SizedBox(height: 245, child: _SpeakerStage(speakers: _speakerUids, user: widget.user, ownerUid: widget.room.ownerUid, isSpeaker: _isSpeaker, connected: _connected, demoMode: _isFounderTrial)),
          Padding(padding: const EdgeInsets.symmetric(horizontal: 20), child: Row(children: [
            const Text('الدردشة', style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w900)),
            const Spacer(),
            if (widget.user != null && widget.user!.uid == widget.room.ownerUid)
              TextButton.icon(onPressed: _showRequests, icon: const Icon(Icons.pan_tool_alt_rounded, size: 14), label: const Text('طلبات المايك', style: TextStyle(fontSize: 10))),
          ])),
          Expanded(child: _RoomChat(roomId: widget.room.id, demoMode: widget.demoMode, localMessages: _isFounderTrial ? _localDemoMessages : const [])),
          _ChatComposer(controller: _messageController, onSend: _sendMessage),
          if (_voiceError != null)
            Padding(padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4), child: Text(_voiceError!, style: const TextStyle(color: Color(0xFFFFA5B4), fontSize: 9), textAlign: TextAlign.center)),
          _RoomControls(
            isSpeaker: _isSpeaker,
            micEnabled: _micEnabled,
            handRaised: _handRaised,
            onMic: _toggleMic,
            onRaiseHand: _raiseHand,
            onLeave: _leaveRoom,
            demoTrial: _isFounderTrial,
          ),
        ])),
      ]),
    );
  }
}

class _SpeakerStage extends StatelessWidget {
  const _SpeakerStage({required this.speakers, required this.user, required this.ownerUid, required this.isSpeaker, required this.connected, this.demoMode = false});
  final List<String> speakers;
  final User? user;
  final String ownerUid;
  final bool isSpeaker;
  final bool connected;
  final bool demoMode;

  @override
  Widget build(BuildContext context) {
    final displayed = speakers.take(5).toList();
    if (displayed.isEmpty) displayed.add(ownerUid.isEmpty ? 'host' : ownerUid);
    while (displayed.length < 5) displayed.add('');
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          for (int i = 0; i < 3; i++) Expanded(child: _SpeakerAvatar(uid: displayed[i], index: i, user: user, isOwner: displayed[i].isNotEmpty && displayed[i] == ownerUid, isMe: (demoMode && displayed[i] == 'demo-founder') || (user != null && displayed[i] == user!.uid), isSpeaker: isSpeaker && ((demoMode && displayed[i] == 'demo-founder') || (user != null && displayed[i] == user!.uid)))),
        ]),
        const SizedBox(height: 17),
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          for (int i = 3; i < 5; i++) SizedBox(width: 105, child: _SpeakerAvatar(uid: displayed[i], index: i, user: user, isOwner: displayed[i].isNotEmpty && displayed[i] == ownerUid, isMe: (demoMode && displayed[i] == 'demo-founder') || (user != null && displayed[i] == user!.uid), isSpeaker: isSpeaker && ((demoMode && displayed[i] == 'demo-founder') || (user != null && displayed[i] == user!.uid)))),
        ]),
      ]),
    );
  }
}

class _SpeakerAvatar extends StatelessWidget {
  const _SpeakerAvatar({required this.uid, required this.index, required this.user, required this.isOwner, required this.isMe, required this.isSpeaker});
  final String uid;
  final int index;
  final User? user;
  final bool isOwner;
  final bool isMe;
  final bool isSpeaker;

  @override
  Widget build(BuildContext context) {
    final empty = uid.isEmpty;
    final colors = [const Color(0xFF855AFF), const Color(0xFF3D8BFF), const Color(0xFFD65DB8), const Color(0xFF3A9C9B), const Color(0xFFB8834D)];
    final name = empty ? 'مقعد متاح' : (isMe ? 'أنت' : (isOwner ? 'صاحب الغرفة' : 'متحدث'));
    final initial = empty ? '+' : (isMe ? ((user?.displayName?.isNotEmpty ?? false) ? user!.displayName!.substring(0, 1) : 'أ') : uid.substring(0, 1).toUpperCase());
    return Column(children: [
      Container(
        width: 65,
        height: 65,
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(shape: BoxShape.circle, gradient: empty ? null : LinearGradient(colors: [colors[index], const Color(0xFFEC79D5)]), border: empty ? Border.all(color: Colors.white38, width: 1, style: BorderStyle.solid) : null, boxShadow: empty ? [] : [BoxShadow(color: colors[index].withValues(alpha: .32), blurRadius: 19, spreadRadius: 1)]),
        child: Container(
          decoration: BoxDecoration(shape: BoxShape.circle, color: empty ? Colors.white.withValues(alpha: .06) : const Color(0xFF1B1B38)),
          child: Center(child: empty ? const Icon(Icons.add_rounded, color: Colors.white60, size: 23) : Text(initial, style: const TextStyle(color: Colors.white, fontSize: 21, fontWeight: FontWeight.w900))),
        ),
      ),
      const SizedBox(height: 6),
      Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: empty ? Colors.white54 : Colors.white, fontSize: 9, fontWeight: FontWeight.w800)),
      const SizedBox(height: 3),
      if (!empty)
        Icon(isSpeaker && isMe ? Icons.mic_rounded : Icons.mic_none_rounded, color: isSpeaker && isMe ? const Color(0xFF75E7B6) : Colors.white60, size: 13)
      else
        const SizedBox(height: 13),
    ]);
  }
}

class _RoomChat extends StatelessWidget {
  const _RoomChat({required this.roomId, required this.demoMode, this.localMessages = const []});
  final String roomId;
  final bool demoMode;
  final List<Map<String, String>> localMessages;

  @override
  Widget build(BuildContext context) {
    if (demoMode) {
      final messages = localMessages.isNotEmpty ? localMessages : const [
        {'name': 'صاحب الغرفة', 'text': 'يا هلا بالجميع، نورتوا المجلس ✨'},
        {'name': 'سارة', 'text': 'مساء الورد على أحلى ناس 💜'},
        {'name': 'ضيف', 'text': 'كيف أجواءكم الليلة؟'},
      ];
      return ListView(
        reverse: true,
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
        children: messages.reversed.map((message) => _ChatLine(
          name: message['name'] ?? 'مستخدم',
          text: message['text'] ?? '',
          color: message['name'] == 'أنت' ? _blue : _gold,
        )).toList(),
      );
    }
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance.collection('rooms').doc(roomId).collection('messages').orderBy('createdAt', descending: true).limit(30).snapshots(),
      builder: (context, snapshot) {
        final docs = snapshot.data?.docs ?? [];
        if (docs.isEmpty) return const Center(child: Text('ابدأ الحديث برسالة لطيفة ✨', style: TextStyle(color: Colors.white54, fontSize: 10)));
        return ListView.builder(
          reverse: true,
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
          itemCount: docs.length,
          itemBuilder: (context, index) {
            final data = docs[index].data();
            return _ChatLine(name: (data['name'] ?? 'مستخدم').toString(), text: (data['text'] ?? '').toString(), color: _blue);
          },
        );
      },
    );
  }
}

class _ChatComposer extends StatelessWidget {
  const _ChatComposer({required this.controller, required this.onSend});
  final TextEditingController controller;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
    child: Row(children: [
      Expanded(child: TextField(
        controller: controller,
        textInputAction: TextInputAction.send,
        onSubmitted: (_) => onSend(),
        style: const TextStyle(color: _text, fontSize: 10),
        decoration: InputDecoration(
          hintText: 'اكتب رسالة للمجلس...',
          hintStyle: const TextStyle(color: Colors.white38, fontSize: 10),
          filled: true,
          fillColor: Colors.black.withValues(alpha: .22),
          contentPadding: const EdgeInsets.symmetric(horizontal: 15, vertical: 10),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(15), borderSide: BorderSide.none),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(15), borderSide: BorderSide(color: Colors.white.withValues(alpha: .08))),
          focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(15), borderSide: const BorderSide(color: _purple)),
        ),
      )),
      const SizedBox(width: 8),
      Material(color: _purple, borderRadius: BorderRadius.circular(14), child: InkWell(borderRadius: BorderRadius.circular(14), onTap: onSend, child: const SizedBox(width: 42, height: 42, child: Icon(Icons.send_rounded, color: Colors.white, size: 18)))),
    ]),
  );
}

class _ChatLine extends StatelessWidget {
  const _ChatLine({required this.name, required this.text, required this.color});
  final String name;
  final String text;
  final Color color;
  @override
  Widget build(BuildContext context) => Padding(padding: const EdgeInsets.only(bottom: 8), child: RichText(text: TextSpan(style: const TextStyle(fontSize: 10.5, height: 1.5), children: [TextSpan(text: '$name  ', style: TextStyle(color: color, fontWeight: FontWeight.w900)), TextSpan(text: text, style: const TextStyle(color: Colors.white70))])));
}

class _RoomControls extends StatelessWidget {
  const _RoomControls({required this.isSpeaker, required this.micEnabled, required this.handRaised, required this.onMic, required this.onRaiseHand, required this.onLeave, this.demoTrial = false});
  final bool isSpeaker;
  final bool micEnabled;
  final bool handRaised;
  final VoidCallback onMic;
  final VoidCallback onRaiseHand;
  final VoidCallback onLeave;
  final bool demoTrial;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(22, 11, 22, 17),
    decoration: BoxDecoration(color: const Color(0xFF0B0D1C).withValues(alpha: .85), border: Border(top: BorderSide(color: Colors.white.withValues(alpha: .08)))),
    child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
      _ControlCircle(icon: Icons.chat_bubble_outline_rounded, label: 'الدردشة', color: _blue, onTap: () => _toast(context, 'اكتب رسالتك في مساحة الدردشة')),
      if (isSpeaker)
        _ControlCircle(icon: micEnabled ? Icons.mic_rounded : Icons.mic_off_rounded, label: demoTrial ? (micEnabled ? 'محاكاة المايك' : 'اختبار المايك') : (micEnabled ? 'كتم' : 'فتح المايك'), color: micEnabled ? const Color(0xFF62D9A7) : _purple, onTap: onMic, large: true)
      else
        _ControlCircle(icon: Icons.pan_tool_alt_rounded, label: handRaised ? 'قيد الانتظار' : 'رفع اليد', color: _purple, onTap: handRaised ? null : onRaiseHand, large: true),
      _ControlCircle(icon: Icons.people_alt_outlined, label: 'المقاعد', color: _gold, onTap: () => _toast(context, '5 مقاعد للمتحدثين و90 للمستمعين')),
      _ControlCircle(icon: Icons.call_end_rounded, label: 'مغادرة', color: const Color(0xFFFF637C), onTap: onLeave),
    ]),
  );
}

class _ControlCircle extends StatelessWidget {
  const _ControlCircle({required this.icon, required this.label, required this.color, required this.onTap, this.large = false});
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback? onTap;
  final bool large;
  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: onTap,
    child: Column(mainAxisSize: MainAxisSize.min, children: [
      AnimatedContainer(duration: const Duration(milliseconds: 170), width: large ? 54 : 43, height: large ? 54 : 43, decoration: BoxDecoration(shape: BoxShape.circle, color: color.withValues(alpha: onTap == null ? .08 : .17), border: Border.all(color: color.withValues(alpha: .35))), child: Icon(icon, color: color.withValues(alpha: onTap == null ? .45 : 1), size: large ? 23 : 19)),
      const SizedBox(height: 5),
      Text(label, style: const TextStyle(color: Colors.white70, fontSize: 8.5, fontWeight: FontWeight.w700)),
    ]),
  );
}

class _RoomTag extends StatelessWidget {
  const _RoomTag({required this.icon, required this.text, required this.color});
  final IconData icon;
  final String text;
  final Color color;
  @override
  Widget build(BuildContext context) => Container(padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6), decoration: BoxDecoration(color: Colors.black.withValues(alpha: .22), borderRadius: BorderRadius.circular(20), border: Border.all(color: Colors.white24)), child: Row(mainAxisSize: MainAxisSize.min, children: [Icon(icon, color: color, size: 7), const SizedBox(width: 5), Text(text, style: TextStyle(color: color, fontSize: 9, fontWeight: FontWeight.w800))]));
}

class _BottomBar extends StatelessWidget {
  const _BottomBar({required this.index, required this.onChanged});
  final int index;
  final ValueChanged<int> onChanged;
  @override
  Widget build(BuildContext context) {
    const items = [
      (Icons.explore_rounded, 'اكتشف'),
      (Icons.meeting_room_rounded, 'غرفي'),
      (Icons.forum_rounded, 'الرسائل'),
      (Icons.person_rounded, 'حسابي'),
    ];
    return Container(
      padding: EdgeInsets.fromLTRB(12, 9, 12, 9 + MediaQuery.of(context).padding.bottom / 2),
      decoration: BoxDecoration(color: const Color(0xFF111426).withValues(alpha: .97), border: Border(top: BorderSide(color: Colors.white.withValues(alpha: .06)))),
      child: Row(children: List.generate(items.length, (i) {
        final active = index == i;
        return Expanded(child: GestureDetector(onTap: () => onChanged(i), behavior: HitTestBehavior.opaque, child: AnimatedContainer(duration: const Duration(milliseconds: 180), padding: const EdgeInsets.symmetric(vertical: 6), decoration: BoxDecoration(color: active ? _purple.withValues(alpha: .14) : Colors.transparent, borderRadius: BorderRadius.circular(14)), child: Column(mainAxisSize: MainAxisSize.min, children: [Icon(items[i].$1, size: 20, color: active ? const Color(0xFFB9A3FF) : _muted), const SizedBox(height: 3), Text(items[i].$2, style: TextStyle(color: active ? _text : _muted, fontSize: 9, fontWeight: active ? FontWeight.w900 : FontWeight.w600))]))));
      })),
    );
  }
}

class WelcomeScreen extends StatefulWidget {
  const WelcomeScreen({super.key, required this.firebaseReady, required this.onPreview});
  final bool firebaseReady;
  final VoidCallback onPreview;
  @override
  State<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends State<WelcomeScreen> {
  bool _loading = false;
  Future<void> _login() async {
    if (!widget.firebaseReady) { _toast(context, 'أضف إعدادات Firebase أولاً. يمكنك مشاهدة المعاينة الآن.'); return; }
    setState(() => _loading = true);
    try { await GoogleAuthService.signIn(); }
    catch (error) { if (mounted) _toast(context, error.toString().replaceFirst('Exception: ', '')); }
    finally { if (mounted) setState(() => _loading = false); }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Stack(children: [
      const Positioned.fill(child: AmbientBackground()),
      Positioned(left: -120, top: 80, child: _GlowOrb(size: 280, color: _purple.withValues(alpha: .18))),
      Positioned(right: -120, bottom: 40, child: _GlowOrb(size: 300, color: _blue.withValues(alpha: .15))),
      SafeArea(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 27), child: Column(children: [
        const Spacer(flex: 2),
        Container(width: 108, height: 108, padding: const EdgeInsets.all(16), decoration: BoxDecoration(borderRadius: BorderRadius.circular(32), gradient: const LinearGradient(colors: [_purple, _blue]), boxShadow: [BoxShadow(color: _purple.withValues(alpha: .28), blurRadius: 35)]), child: Image.asset('assets/sawt_icon.png')),
        const SizedBox(height: 22),
        const Text('SAWT', style: TextStyle(color: _text, fontSize: 40, fontWeight: FontWeight.w900, letterSpacing: 4)),
        const Text('صَوْت', style: TextStyle(color: Color(0xFFC5B4FF), fontSize: 17, fontWeight: FontWeight.w800)),
        const SizedBox(height: 12),
        const Text('الصوت يجمعنا', style: TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w900)),
        const SizedBox(height: 6),
        const Text('ادخل مجالس جديدة، تعرّف على أصدقاء،\nواصنع لحظات تبقى.', textAlign: TextAlign.center, style: TextStyle(color: _muted, fontSize: 11, height: 1.8)),
        const Spacer(flex: 2),
        _GradientButton(label: _loading ? 'جارٍ تسجيل الدخول...' : 'المتابعة باستخدام Google', icon: Icons.login_rounded, onTap: _loading ? null : _login),
        const SizedBox(height: 12),
        OutlinedButton.icon(onPressed: widget.onPreview, icon: const Icon(Icons.spatial_audio_off_rounded, size: 17), style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(49), side: BorderSide(color: Colors.white.withValues(alpha: .15)), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))), label: Text(widget.firebaseReady ? 'ابدأ الغرفة الصوتية كضيف' : 'معاينة الواجهة فقط', style: const TextStyle(color: _text, fontSize: 11, fontWeight: FontWeight.w800))),
        const SizedBox(height: 17),
        Text(widget.firebaseReady ? 'لا يلزم بريد أو كلمة مرور للتجربة الصوتية.' : 'المعاينة المحلية لا تتصل بالصوت حتى ربط Firebase.', textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFF707590), fontSize: 9)),
        const Spacer(),
      ]))),
    ]),
  );
}

class LoadingScreen extends StatelessWidget {
  const LoadingScreen({super.key});
  @override
  Widget build(BuildContext context) => const Scaffold(backgroundColor: _bg, body: Center(child: CircularProgressIndicator(color: _purple)));
}

class _SimplePage extends StatelessWidget {
  const _SimplePage({required this.title, required this.subtitle, required this.icon, required this.message});
  final String title;
  final String subtitle;
  final IconData icon;
  final String message;
  @override
  Widget build(BuildContext context) => _PageScaffold(title: title, subtitle: subtitle, child: EmptyState(icon: icon, title: title, subtitle: message));
}

class _PageScaffold extends StatelessWidget {
  const _PageScaffold({required this.title, required this.subtitle, required this.child});
  final String title;
  final String subtitle;
  final Widget child;
  @override
  Widget build(BuildContext context) => SafeArea(child: CustomScrollView(physics: const BouncingScrollPhysics(), slivers: [
    SliverPadding(padding: const EdgeInsets.fromLTRB(20, 20, 20, 22), sliver: SliverToBoxAdapter(child: _SectionTitle(title: title, subtitle: subtitle))),
    SliverPadding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 120), sliver: SliverToBoxAdapter(child: child)),
  ]));
}

class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.title, required this.subtitle});
  final IconData icon;
  final String title;
  final String subtitle;
  @override
  Widget build(BuildContext context) => Container(width: double.infinity, padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28), decoration: BoxDecoration(color: _panel.withValues(alpha: .75), borderRadius: BorderRadius.circular(22), border: Border.all(color: Colors.white.withValues(alpha: .06))), child: Column(children: [Container(width: 58, height: 58, decoration: BoxDecoration(color: _purple.withValues(alpha: .15), borderRadius: BorderRadius.circular(19)), child: Icon(icon, color: const Color(0xFFB9A3FF), size: 27)), const SizedBox(height: 12), Text(title, style: const TextStyle(color: _text, fontWeight: FontWeight.w900, fontSize: 13)), const SizedBox(height: 5), Text(subtitle, textAlign: TextAlign.center, style: const TextStyle(color: _muted, fontSize: 10, height: 1.6))]));
}

class _GradientButton extends StatelessWidget {
  const _GradientButton({required this.label, required this.icon, required this.onTap});
  final String label;
  final IconData icon;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => Material(
    color: Colors.transparent,
    child: InkWell(onTap: onTap, borderRadius: BorderRadius.circular(16), child: Ink(decoration: BoxDecoration(gradient: LinearGradient(colors: onTap == null ? [_muted, _muted] : [_purple, _blue]), borderRadius: BorderRadius.circular(16), boxShadow: onTap == null ? [] : [BoxShadow(color: _purple.withValues(alpha: .2), blurRadius: 18, offset: const Offset(0, 8))]), child: SizedBox(height: 51, child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [Icon(icon, color: Colors.white, size: 20), const SizedBox(width: 9), Text(label, style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w900))])))),
  );
}

class _RoundIconButton extends StatelessWidget {
  const _RoundIconButton({required this.icon, required this.onTap});
  final IconData icon;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Material(color: Colors.white.withValues(alpha: .07), shape: const CircleBorder(), child: InkWell(customBorder: const CircleBorder(), onTap: onTap, child: SizedBox(width: 39, height: 39, child: Icon(icon, color: _text, size: 19))));
}

class RoomStyle {
  const RoomStyle(this.id, this.name, this.colors, this.icon, this.assetPath);
  final String id;
  final String name;
  final List<Color> colors;
  final IconData icon;
  final String assetPath;
  static const all = <RoomStyle>[
    RoomStyle('nebula', 'المجرة', [Color(0xFF44256F), Color(0xFF172650)], Icons.auto_awesome_rounded, 'assets/rooms/nebula.jpg'),
    RoomStyle('royal', 'ملكي', [Color(0xFF603C2A), Color(0xFF201629)], Icons.workspace_premium_rounded, 'assets/rooms/royal.jpg'),
    RoomStyle('ocean', 'المحيط', [Color(0xFF07556C), Color(0xFF15294D)], Icons.waves_rounded, 'assets/rooms/ocean.jpg'),
    RoomStyle('forest', 'الغابة', [Color(0xFF18584C), Color(0xFF192B3B)], Icons.park_rounded, 'assets/rooms/forest.jpg'),
    RoomStyle('cyber', 'نيون', [Color(0xFF4C1F67), Color(0xFF17366D)], Icons.bolt_rounded, 'assets/rooms/cyber.jpg'),
    RoomStyle('desert', 'الغروب', [Color(0xFF8B4A46), Color(0xFF38284F)], Icons.wb_twilight_rounded, 'assets/rooms/desert.jpg'),
  ];
  static RoomStyle of(String id) => all.firstWhere((e) => e.id == id, orElse: () => all.first);
}

class AmbientBackground extends StatelessWidget {
  const AmbientBackground({super.key});
  @override
  Widget build(BuildContext context) => Stack(children: [
    const DecoratedBox(decoration: BoxDecoration(color: _bg), child: SizedBox.expand()),
    Positioned(top: -120, left: -100, child: _GlowOrb(size: 300, color: _purple.withValues(alpha: .12))),
    Positioned(bottom: 100, right: -160, child: _GlowOrb(size: 330, color: _blue.withValues(alpha: .08))),
  ]);
}

class _GlowOrb extends StatelessWidget {
  const _GlowOrb({required this.size, required this.color});
  final double size;
  final Color color;
  @override
  Widget build(BuildContext context) => IgnorePointer(child: Container(width: size, height: size, decoration: BoxDecoration(shape: BoxShape.circle, gradient: RadialGradient(colors: [color, color.withValues(alpha: 0)]))));
}

class StarPainter extends CustomPainter {
  const StarPainter({required this.seed, required this.density});
  final int seed;
  final int density;
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = Colors.white.withValues(alpha: .26);
    for (int i = 0; i < density; i++) {
      final x = ((i * 73 + seed * 19) % 997) / 997 * size.width;
      final y = ((i * 137 + seed * 31) % 991) / 991 * size.height;
      final r = (i % 5 == 0) ? 1.5 : .75;
      paint.color = Colors.white.withValues(alpha: (i % 4 == 0) ? .42 : .19);
      canvas.drawCircle(Offset(x, y), r, paint);
    }
    final ring = Paint()..style = PaintingStyle.stroke..strokeWidth = 1..color = Colors.white.withValues(alpha: .055);
    canvas.drawCircle(Offset(size.width * .83, size.height * .16), size.width * .23, ring);
    canvas.drawCircle(Offset(size.width * .83, size.height * .16), size.width * .31, ring);
  }
  @override
  bool shouldRepaint(covariant StarPainter oldDelegate) => oldDelegate.seed != seed || oldDelegate.density != density;
}

String _format(int value) {
  final raw = value.toString();
  final out = StringBuffer();
  for (int i = 0; i < raw.length; i++) {
    if (i > 0 && (raw.length - i) % 3 == 0) out.write(',');
    out.write(raw[i]);
  }
  return out.toString();
}

void _toast(BuildContext context, String message) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message, textAlign: TextAlign.center)));
}
