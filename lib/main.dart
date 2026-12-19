import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart' show kDebugMode, kReleaseMode;
import 'package:flutter/material.dart';
import 'package:flutter_stripe/flutter_stripe.dart';

import 'auth/auth_routing.dart';
import 'auth/password_policy.dart';
import 'auth/verify_email_screen.dart';
import 'config/app_config.dart';
import 'firebase_options.dart';

import 'customer/booking_store.dart';
import 'customer/profile/settings_screen.dart' show openPrivacyPolicy;
import 'data/session.dart';
import 'theme/app_colors.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // Draw something straight away; Firebase starts up inside AppBootstrap.
  runApp(const AppBootstrap());
}

// =========================================================
// 0. STARTUP: initialise Firebase, then show the app
// =========================================================

/// Shows a loading screen while Firebase starts, an error screen with
/// "Try again" if it fails, and the real app once it's ready.
class AppBootstrap extends StatefulWidget {
  const AppBootstrap({super.key});

  @override
  State<AppBootstrap> createState() => _AppBootstrapState();
}

class _AppBootstrapState extends State<AppBootstrap> {
  late Future<StartupDestination> _startup = _initFirebase();

  /// Starts Firebase, then works out which screen the app should open on.
  static Future<StartupDestination> _initFirebase() async {
    // On "Try again" (or a hot restart) Firebase may already be running.
    if (Firebase.apps.isEmpty) {
      await Firebase.initializeApp(
        options: DefaultFirebaseOptions.currentPlatform,
      ).timeout(const Duration(seconds: 20));
    }
    // Firebase Auth on iOS / Android keeps the signed-in user in the
    // Keychain / app storage by itself, so the session survives restarts.
    // (setPersistence() is web-only in FlutterFire and isn't needed here.)
    Session.instance.start(); // follows sign-in + the user's Firestore profile
    BookingStore.instance.start(); // syncs bookings with Firestore
    await _initStripe();
    return _resolveStartupDestination();
  }

  /// Waits for Firebase Auth to finish restoring the saved session (the first
  /// authStateChanges event), then picks the first screen:
  ///  - signed out                         → Welcome
  ///  - signed-in customer, not verified   → Verify your email
  ///  - signed in with a valid role        → that role's home screen
  /// Never signs the user out: if something can't be checked (e.g. offline
  /// with nothing cached) it falls back to Welcome and the user stays signed in.
  static Future<StartupDestination> _resolveStartupDestination() async {
    User? user;
    try {
      user = await FirebaseAuth.instance.authStateChanges().first.timeout(
        const Duration(seconds: 10),
      );
    } catch (e) {
      debugPrint('Startup: auth state not reported in time: $e');
      user = FirebaseAuth.instance.currentUser;
    }
    if (user == null) return const StartupDestination.welcome();

    final String? role;
    try {
      role = await _fetchRoleForStartup(user.uid);
    } catch (e) {
      debugPrint('Startup: could not load the user\'s role: $e');
      return const StartupDestination.welcome();
    }

    if (mustVerifyEmail(user, role)) {
      // The cached user says "not verified" — they may have verified since.
      try {
        await user.reload().timeout(const Duration(seconds: 8));
        final fresh = FirebaseAuth.instance.currentUser;
        if (fresh == null) return const StartupDestination.welcome();
        if (mustVerifyEmail(fresh, role)) {
          return const StartupDestination.verifyEmail();
        }
      } catch (e) {
        debugPrint('Startup: email-verification refresh skipped: $e');
        return const StartupDestination.verifyEmail();
      }
    }

    if (homeRouteForRole(role) == null) {
      // No profile / no valid role: let the login screen explain it.
      return const StartupDestination.welcome();
    }
    return StartupDestination.home(role!);
  }

  /// The role from users/{uid}: from the server, or from Firestore's offline
  /// cache when there's no connection.
  static Future<String?> _fetchRoleForStartup(String uid) async {
    final doc = FirebaseFirestore.instance.collection('users').doc(uid);
    try {
      final snap = await doc.get().timeout(const Duration(seconds: 8));
      return snap.data()?['role'] as String?;
    } catch (e) {
      final cached = await doc.get(const GetOptions(source: Source.cache));
      return cached.data()?['role'] as String?;
    }
  }

  /// Payments are optional at startup: if Stripe can't be set up, the app
  /// still opens and the payment screen explains why it can't take payments.
  static Future<void> _initStripe() async {
    if (!AppConfig.paymentsEnabled) {
      if (AppConfig.paymentsSupportedOnThisDevice) {
        debugPrint(
          'Stripe: no STRIPE_PUBLISHABLE_KEY — run with '
          '--dart-define-from-file=config/stripe.test.json',
        );
      }
      return;
    }
    if (kReleaseMode && AppConfig.isStripeTestMode) {
      debugPrint('Stripe: WARNING — release build is using a TEST key.');
    }
    try {
      Stripe.publishableKey = AppConfig.stripePublishableKey;
      if (AppConfig.appleMerchantId.isNotEmpty) {
        Stripe.merchantIdentifier = AppConfig.appleMerchantId;
      }
      await Stripe.instance.applySettings().timeout(
        const Duration(seconds: 10),
      );
    } catch (e) {
      debugPrint('Stripe failed to initialise: $e');
    }
  }

  void _retry() => setState(() => _startup = _initFirebase());

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<StartupDestination>(
      future: _startup,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const _StartupScreen(child: _StartupLoading());
        }
        if (snapshot.hasError) {
          debugPrint('Firebase failed to start: ${snapshot.error}');
          return _StartupScreen(
            child: _StartupError(error: snapshot.error!, onRetry: _retry),
          );
        }
        return SalonApp(
          startup: snapshot.data ?? const StartupDestination.welcome(),
        );
      },
    );
  }
}

/// Minimal app shell for the loading / error screens (Firebase isn't ready,
/// so nothing here may touch Firebase).
class _StartupScreen extends StatelessWidget {
  final Widget child;
  const _StartupScreen({required this.child});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Salon App',
      theme: buildAppTheme(),
      home: Scaffold(
        body: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32),
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}

class _StartupLoading extends StatelessWidget {
  const _StartupLoading();

  @override
  Widget build(BuildContext context) {
    return const Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'Divine Aesthetics & Beauty',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600),
        ),
        SizedBox(height: 28),
        SizedBox(
          width: 32,
          height: 32,
          child: CircularProgressIndicator(
            strokeWidth: 3,
            color: Color(0xFFC5A059),
          ),
        ),
        SizedBox(height: 16),
        Text('Loading…', style: TextStyle(color: Colors.black54)),
      ],
    );
  }
}

class _StartupError extends StatelessWidget {
  final Object error;
  final VoidCallback onRetry;
  const _StartupError({required this.error, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    final notConfigured = error is UnsupportedError;
    final timedOut = error is TimeoutException;
    final message = notConfigured
        ? 'Firebase isn\'t set up for this app yet.\n'
              'Run `flutterfire configure` in the project folder, then restart the app.'
        : timedOut
        ? 'Starting up is taking too long. Check your internet connection and try again.'
        : 'Something went wrong while starting the app. Please try again.';

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.cloud_off_rounded, size: 48, color: Colors.black45),
        const SizedBox(height: 16),
        const Text(
          'Couldn\'t start the app',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 10),
        Text(
          message,
          textAlign: TextAlign.center,
          style: const TextStyle(color: Colors.black54, height: 1.4),
        ),
        if (kDebugMode) ...[
          const SizedBox(height: 12),
          Text(
            '$error',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 11, color: Colors.black38),
          ),
        ],
        const SizedBox(height: 24),
        FilledButton.icon(
          onPressed: onRetry,
          icon: const Icon(Icons.refresh),
          label: const Text('Try again'),
        ),
      ],
    );
  }
}

/// The screen the app opens on, decided once auth state has been restored.
class StartupDestination {
  /// The signed-in user's role when opening on their home screen.
  final String? role;
  final bool verifyEmail;

  const StartupDestination.welcome() : role = null, verifyEmail = false;
  const StartupDestination.verifyEmail() : role = null, verifyEmail = true;
  const StartupDestination.home(String this.role) : verifyEmail = false;
}

class SalonApp extends StatelessWidget {
  final StartupDestination startup;

  const SalonApp({
    super.key,
    this.startup = const StartupDestination.welcome(),
  });

  /// Welcome always stays the bottom route, so every "Log out"
  /// (popUntil isFirst) still lands there; a restored session opens with the
  /// user's home screen (or "Verify your email") pushed on top of it.
  List<Route<dynamic>> _initialRoutes(String _) {
    final welcome = MaterialPageRoute<void>(
      builder: (_) => const WelcomeScreen(),
    );
    if (startup.verifyEmail) {
      return [
        welcome,
        MaterialPageRoute<void>(builder: (_) => const VerifyEmailScreen()),
      ];
    }
    final home = homeRouteForRole(startup.role);
    return [welcome, ?home];
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Salon App',
      theme: buildAppTheme(),
      // Web / Chrome හිදී Phone Screen Frame එකක් ලෙස මැදින් පෙන්වන Wrapper එක
      builder: (context, child) {
        return Container(
          color: const Color(0xFF181818),
          child: Center(
            child: Container(
              width: 412, // Phone Screen Width
              height: 870, // Phone Screen Height
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(40),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.6),
                    blurRadius: 30,
                    spreadRadius: 5,
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(40),
                child: child,
              ),
            ),
          ),
        );
      },
      onGenerateInitialRoutes: _initialRoutes,
      // The app has no named routes; this just gives MaterialApp a Navigator
      // (it can't take `home` together with onGenerateInitialRoutes).
      onGenerateRoute: (_) =>
          MaterialPageRoute<void>(builder: (_) => const WelcomeScreen()),
    );
  }
}

// =========================================================
// 1. WELCOME SCREEN
// =========================================================
class WelcomeScreen extends StatelessWidget {
  const WelcomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        children: [
          // Background Image
          Container(
            decoration: const BoxDecoration(
              image: DecorationImage(
                image: NetworkImage(
                  'https://images.unsplash.com/photo-1560066984-138dadb4c035?q=80&w=1000',
                ),
                fit: BoxFit.cover,
              ),
            ),
          ),

          // Gradient Overlay
          Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.transparent,
                  Colors.black.withValues(alpha: 0.2),
                  Colors.black.withValues(alpha: 0.85),
                ],
                stops: const [0.4, 0.65, 1.0],
              ),
            ),
          ),

          // Main Content
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.end,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Look Great,\nFeel Confident',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 38,
                      fontWeight: FontWeight.bold,
                      height: 1.15,
                      letterSpacing: -0.5,
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Premium salon experience\nright at your fingertips.',
                    style: TextStyle(
                      color: Colors.white70,
                      fontSize: 15,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 36),

                  // Get Started Button
                  GestureDetector(
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (context) => const AuthScreen(),
                        ),
                      );
                    },
                    child: Container(
                      height: 56,
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(30),
                        border: Border.all(
                          color: const Color(0xFFC5A059).withValues(alpha: 0.7),
                          width: 1.5,
                        ),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const SizedBox(width: 32),
                          const Text(
                            'Get Started',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Container(
                            width: 36,
                            height: 36,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: Colors.white,
                                width: 1.5,
                              ),
                            ),
                            child: const Icon(
                              Icons.arrow_forward_rounded,
                              color: Colors.white,
                              size: 18,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// =========================================================
// 2. LOGIN / SIGN UP SCREEN WITH MULTI-ROLE ROUTING
// =========================================================
class AuthScreen extends StatefulWidget {
  /// Open on the sign-up form instead of login.
  final bool startWithSignUp;

  const AuthScreen({super.key, this.startWithSignUp = false});

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  late bool isLogin = !widget.startWithSignUp;
  bool obscurePassword = true;
  bool agreeToTerms = false;

  // Controllers for Email & Password input
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _emailController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();

  bool _isLoading = false;
  bool _isSendingReset = false;

  void _showError(String message, {Color color = Colors.red}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message), backgroundColor: color));
  }

  String _authErrorMessage(FirebaseAuthException e) {
    switch (e.code) {
      case 'email-already-in-use':
        return 'An account already exists for that email. Try logging in.';
      case 'weak-password':
      case 'password-does-not-meet-requirements':
        return kPasswordPolicyMessage;
      case 'invalid-email':
        return 'That email address is not valid.';
      case 'user-disabled':
        return 'This account has been disabled.';
      case 'user-not-found':
      case 'wrong-password':
      case 'invalid-credential':
        return 'Incorrect email or password.';
      case 'too-many-requests':
        return 'Too many attempts. Please try again later.';
      case 'network-request-failed':
        return 'No internet connection. Please try again.';
      default:
        return e.message ?? 'Login failed. Please try again.';
    }
  }

  // Forgot password: email a reset link to the address in the email field.
  Future<void> _handleForgotPassword() async {
    if (_isSendingReset) return;
    final email = _emailController.text.trim();

    if (email.isEmpty) {
      _showError(
        'Enter your email address above, then tap "Forgot password?" again.',
        color: Colors.orange,
      );
      return;
    }

    setState(() => _isSendingReset = true);
    try {
      await FirebaseAuth.instance.sendPasswordResetEmail(email: email);
      // Same message whether or not the account exists, so the form can't be
      // used to find out which emails are registered.
      _showError(
        'If an account exists for $email, a password reset link is on its way. '
        'Check your inbox (and spam folder).',
        color: Colors.green,
      );
    } on FirebaseAuthException catch (e) {
      switch (e.code) {
        case 'user-not-found':
          // Treat like success (see above).
          _showError(
            'If an account exists for $email, a password reset link is on its way. '
            'Check your inbox (and spam folder).',
            color: Colors.green,
          );
        case 'invalid-email':
          _showError('That email address is not valid.');
        case 'too-many-requests':
          _showError(
            'Too many requests. Please wait a few minutes and try again.',
          );
        case 'network-request-failed':
          _showError('No internet connection. Please try again.');
        default:
          _showError(
            e.message ?? 'Could not send the reset email. Please try again.',
          );
      }
    } catch (_) {
      _showError('Could not send the reset email. Please try again.');
    } finally {
      if (mounted) setState(() => _isSendingReset = false);
    }
  }

  // Login Handle Logic: Firebase Auth sign-in, then role lookup in Firestore
  Future<void> _handleLogin() async {
    if (_isLoading) return;

    final email = _emailController.text.trim();
    final password = _passwordController.text;

    if (email.isEmpty || password.isEmpty) {
      _showError('Please fill in all fields!');
      return;
    }

    setState(() => _isLoading = true);
    try {
      final credential = await FirebaseAuth.instance.signInWithEmailAndPassword(
        email: email,
        password: password,
      );
      final uid = credential.user!.uid;

      final userDoc = await FirebaseFirestore.instance
          .collection('users')
          .doc(uid)
          .get();

      if (!userDoc.exists) {
        await FirebaseAuth.instance.signOut();
        _showError('No user profile found for this account.');
        return;
      }

      final role = userDoc.data()?['role'] as String?;
      if (!mounted) return;

      // Customers must verify their email first (staff are exempt).
      if (mustVerifyEmail(credential.user, role)) {
        Navigator.pushReplacement(
          context,
          MaterialPageRoute<void>(builder: (_) => const VerifyEmailScreen()),
        );
        return;
      }
      await _navigateForRole(role);
    } on FirebaseAuthException catch (e) {
      _showError(_authErrorMessage(e));
    } on FirebaseException catch (e) {
      // Firestore errors (e.g. permission-denied, unavailable)
      _showError('Could not load your profile: ${e.message ?? e.code}');
    } catch (e) {
      _showError('Something went wrong: $e');
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  // Role-based navigation after login (see auth/auth_routing.dart)
  Future<void> _navigateForRole(String? role) async {
    if (!mounted) return;
    final home = homeRouteForRole(role);
    if (home != null) {
      Navigator.push(context, home);
      return;
    }
    await FirebaseAuth.instance.signOut();
    _showError(
      'Your account has no valid role assigned. Please contact the salon.',
      color: Colors.orange,
    );
  }

  // Sign-up Logic: new accounts are always created as customers
  Future<void> _handleSignUp() async {
    if (_isLoading) return;

    final name = _nameController.text.trim();
    final email = _emailController.text.trim();
    final password = _passwordController.text;

    if (name.isEmpty || email.isEmpty || password.isEmpty) {
      _showError('Please fill in all fields!');
      return;
    }
    final passwordError = validatePassword(password);
    if (passwordError != null) {
      _showError(passwordError);
      return;
    }
    if (!agreeToTerms) {
      _showError(
        'Please agree to the terms & conditions.',
        color: Colors.orange,
      );
      return;
    }

    setState(() => _isLoading = true);
    User? newUser;
    try {
      final credential = await FirebaseAuth.instance
          .createUserWithEmailAndPassword(email: email, password: password);
      newUser = credential.user!;

      try {
        await FirebaseFirestore.instance
            .collection('users')
            .doc(newUser.uid)
            .set({
              'name': name,
              'email': email,
              'role': 'customer',
              'createdAt': FieldValue.serverTimestamp(),
            });
      } catch (_) {
        // Don't leave an Auth account with no profile behind.
        await newUser.delete();
        rethrow;
      }

      await newUser.updateDisplayName(name);

      // Email the verification link. If sending fails, the Verify screen
      // lets them resend, so sign-up itself still succeeds.
      var sent = false;
      try {
        await newUser.sendEmailVerification();
        sent = true;
      } catch (e) {
        debugPrint('Could not send verification email: $e');
      }
      if (!mounted) return;
      Navigator.pushReplacement(
        context,
        MaterialPageRoute<void>(
          builder: (_) => VerifyEmailScreen(emailJustSent: sent),
        ),
      );
    } on FirebaseAuthException catch (e) {
      _showError(_authErrorMessage(e));
    } on FirebaseException catch (e) {
      _showError('Could not create your profile: ${e.message ?? e.code}');
    } catch (e) {
      _showError('Something went wrong: $e');
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        children: [
          // Background Image
          Container(
            decoration: const BoxDecoration(
              image: DecorationImage(
                // Bundled at 1600×2400; decoded at 1200px wide to keep
                // memory use low on the login screen.
                image: ResizeImage(
                  AssetImage('lib/assets/images/loginscreen2.jpg'),
                  width: 1200,
                ),
                fit: BoxFit.cover,
              ),
            ),
          ),

          // Dark Overlay
          Container(color: Colors.black.withValues(alpha: 0.25)),

          // Back Button
          SafeArea(
            child: IconButton(
              icon: const Icon(Icons.arrow_back_ios_new, color: Colors.white),
              onPressed: () => Navigator.pop(context),
            ),
          ),

          // Glass Card Form
          Align(
            alignment: Alignment.bottomCenter,
            child: SingleChildScrollView(
              child: Container(
                margin: const EdgeInsets.all(20),
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(30),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.3),
                    width: 1.5,
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Toggle Bar (Login / Sign Up)
                    Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(30),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: GestureDetector(
                              onTap: () => setState(() => isLogin = true),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 12,
                                ),
                                decoration: BoxDecoration(
                                  color: isLogin
                                      ? Colors.white.withValues(alpha: 0.3)
                                      : Colors.transparent,
                                  borderRadius: BorderRadius.circular(25),
                                ),
                                child: const Center(
                                  child: Text(
                                    'Login',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          Expanded(
                            child: GestureDetector(
                              onTap: () => setState(() => isLogin = false),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 12,
                                ),
                                decoration: BoxDecoration(
                                  color: !isLogin
                                      ? Colors.white.withValues(alpha: 0.3)
                                      : Colors.transparent,
                                  borderRadius: BorderRadius.circular(25),
                                ),
                                child: const Center(
                                  child: Text(
                                    'Sign Up',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),

                    // Full Name Field (sign up only)
                    if (!isLogin) ...[
                      const Text(
                        'Full Name',
                        style: TextStyle(color: Colors.white70, fontSize: 13),
                      ),
                      const SizedBox(height: 6),
                      TextField(
                        controller: _nameController,
                        textCapitalization: TextCapitalization.words,
                        style: const TextStyle(color: Colors.white),
                        decoration: InputDecoration(
                          hintText: 'Your name',
                          hintStyle: const TextStyle(color: Colors.white38),
                          prefixIcon: const Icon(
                            Icons.person_outline,
                            color: Colors.white70,
                          ),
                          filled: true,
                          fillColor: Colors.white.withValues(alpha: 0.15),
                          contentPadding: const EdgeInsets.symmetric(
                            vertical: 14,
                          ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(16),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                    ],

                    // Email Field
                    const Text(
                      'Email Address',
                      style: TextStyle(color: Colors.white70, fontSize: 13),
                    ),
                    const SizedBox(height: 6),
                    TextField(
                      controller: _emailController,
                      keyboardType: TextInputType.emailAddress,
                      autocorrect: false,
                      style: const TextStyle(color: Colors.white),
                      decoration: InputDecoration(
                        hintText: 'Email',
                        hintStyle: const TextStyle(color: Colors.white38),
                        prefixIcon: const Icon(
                          Icons.email_outlined,
                          color: Colors.white70,
                        ),
                        filled: true,
                        fillColor: Colors.white.withValues(alpha: 0.15),
                        contentPadding: const EdgeInsets.symmetric(
                          vertical: 14,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(16),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),

                    // Password Field
                    const Text(
                      'Password',
                      style: TextStyle(color: Colors.white70, fontSize: 13),
                    ),
                    const SizedBox(height: 6),
                    TextField(
                      controller: _passwordController,
                      obscureText: obscurePassword,
                      style: const TextStyle(color: Colors.white),
                      decoration: InputDecoration(
                        hintText: 'Password',
                        hintStyle: const TextStyle(color: Colors.white38),
                        helperText: isLogin ? null : kPasswordRequirementHint,
                        helperMaxLines: 2,
                        helperStyle: const TextStyle(
                          color: Colors.white60,
                          fontSize: 11,
                        ),
                        prefixIcon: const Icon(
                          Icons.lock_outline,
                          color: Colors.white70,
                        ),
                        suffixIcon: IconButton(
                          icon: Icon(
                            obscurePassword
                                ? Icons.visibility_off_outlined
                                : Icons.visibility_outlined,
                            color: Colors.white70,
                          ),
                          onPressed: () {
                            setState(() {
                              obscurePassword = !obscurePassword;
                            });
                          },
                        ),
                        filled: true,
                        fillColor: Colors.white.withValues(alpha: 0.15),
                        contentPadding: const EdgeInsets.symmetric(
                          vertical: 14,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(16),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),

                    // Forgot Password / Terms Checkbox
                    if (isLogin)
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton(
                          onPressed: _isSendingReset || _isLoading
                              ? null
                              : _handleForgotPassword,
                          child: Text(
                            _isSendingReset ? 'Sending…' : 'Forgot password?',
                            style: TextStyle(
                              color: Colors.white70,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      )
                    else
                      Row(
                        children: [
                          Theme(
                            data: ThemeData(
                              unselectedWidgetColor: Colors.white70,
                            ),
                            child: Checkbox(
                              value: agreeToTerms,
                              onChanged: (val) {
                                setState(() => agreeToTerms = val ?? false);
                              },
                              activeColor: Colors.white.withValues(alpha: 0.3),
                              checkColor: Colors.white,
                            ),
                          ),
                          const Text(
                            'I agree with the ',
                            style: TextStyle(
                              color: Colors.white70,
                              fontSize: 12,
                            ),
                          ),
                          Expanded(
                            child: GestureDetector(
                              onTap: () => openPrivacyPolicy(context),
                              child: const Text(
                                'terms & privacy policy',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 12,
                                  decoration: TextDecoration.underline,
                                  decorationColor: Colors.white,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),

                    const SizedBox(height: 16),

                    // Action Button Linked to Logic
                    SizedBox(
                      width: double.infinity,
                      height: 52,
                      child: ElevatedButton(
                        onPressed: _isLoading
                            ? null
                            : (isLogin ? _handleLogin : _handleSignUp),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.white.withValues(alpha: 0.25),
                          disabledBackgroundColor: Colors.white.withValues(
                            alpha: 0.25,
                          ),
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                            side: BorderSide(
                              color: Colors.white.withValues(alpha: 0.4),
                            ),
                          ),
                        ),
                        child: _isLoading
                            ? const SizedBox(
                                width: 22,
                                height: 22,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.5,
                                  color: Colors.white,
                                ),
                              )
                            : Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text(
                                    isLogin ? 'Login' : 'Create Account',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 16,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  const Icon(
                                    Icons.arrow_forward,
                                    color: Colors.white,
                                    size: 20,
                                  ),
                                ],
                              ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// Manager screens are in lib/manager/, worker screens in lib/worker/.
