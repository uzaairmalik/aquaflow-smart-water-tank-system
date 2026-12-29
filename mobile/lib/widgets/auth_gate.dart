// lib/widgets/auth_gate.dart
// Session verification gate with Stitch UI 2.0 Splash Screen.

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:google_fonts/google_fonts.dart';
import '../providers/auth_provider.dart';
import '../app.dart';
import '../screens/auth/login_screen.dart';
import '../config/theme_config.dart';

class AuthGate extends StatefulWidget {
  const AuthGate({super.key});

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  bool _splashDurationElapsed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _startInitFlow();
      }
    });
  }

  Future<void> _startInitFlow() async {
    final sessionCheck = context.read<AuthProvider>().checkStoredSession();
    final minSplashDuration = Future.delayed(const Duration(milliseconds: 600));

    await Future.wait([sessionCheck, minSplashDuration]);
    if (mounted) {
      setState(() {
        _splashDurationElapsed = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final authProvider = context.watch<AuthProvider>();

    final Widget child;
    if (!_splashDurationElapsed || authProvider.status == AuthStatus.unknown) {
      child = const _SplashScreen(key: ValueKey('splash'));
    } else {
      switch (authProvider.status) {
        case AuthStatus.authenticated:
          child = const MainScreen(key: ValueKey('main'));
          break;
        case AuthStatus.unauthenticated:
          child = const LoginScreen(key: ValueKey('login'));
          break;
        case AuthStatus.unknown:
          child = const _SplashScreen(key: ValueKey('splash'));
          break;
      }
    }

    // Soft cross-fade between splash, login and the main app instead of a
    // hard cut. Same screens, same routing decisions as before.
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 350),
      switchInCurve: Curves.easeOut,
      switchOutCurve: Curves.easeIn,
      child: child,
    );
  }
}

class _SplashScreen extends StatelessWidget {
  const _SplashScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AquaFlowColors.background,
      body: Stack(
        children: [
          // Main Center Content (gentle fade + rise on first paint)
          Center(
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 0.0, end: 1.0),
              duration: const Duration(milliseconds: 600),
              curve: Curves.easeOutCubic,
              builder: (context, t, child) => Opacity(
                opacity: t,
                child: Transform.translate(
                  offset: Offset(0, 12 * (1 - t)),
                  child: child,
                ),
              ),
              child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                // Logo inside soft ceramic circle
                Container(
                  width: 96,
                  height: 96,
                  decoration: BoxDecoration(
                    color: AquaFlowColors.surfaceContainerLow,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: AquaFlowColors.primary.withValues(alpha: 0.12),
                      width: 1,
                    ),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x0A0F1D23),
                        blurRadius: 16,
                        offset: Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Center(
                    child: Image.asset(
                      'assets/images/logo.png',
                      width: 52,
                      height: 52,
                      errorBuilder: (context, error, stackTrace) {
                        return const Icon(
                          Icons.water_drop_rounded,
                          size: 48,
                          color: AquaFlowColors.primaryContainer,
                        );
                      },
                    ),
                  ),
                ),
                const SizedBox(height: 24),

                // Brand Headline
                Text(
                  'AquaFlow',
                  style: GoogleFonts.bricolageGrotesque(
                    color: AquaFlowColors.textPrimary,
                    fontSize: 32,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -0.6,
                  ),
                ),
                const SizedBox(height: 6),

                // Subtitle
                Text(
                  'SMART WATER TANK SYSTEM',
                  style: GoogleFonts.dmSans(
                    color: AquaFlowColors.textSecondary,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 1.2,
                  ),
                ),
                const SizedBox(height: 48),

                // Connecting Sensors Spinner & Label
                const SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(
                    valueColor: AlwaysStoppedAnimation<Color>(AquaFlowColors.primaryContainer),
                    strokeWidth: 2.5,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'Connecting sensors',
                  style: GoogleFonts.dmSans(
                    color: AquaFlowColors.tertiary,
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
            ),
          ),

          // Bottom Decorative Wave Silhouette (Stitch UI)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: SizedBox(
              height: 100,
              child: CustomPaint(
                painter: _BottomWavePainter(),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _BottomWavePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = AquaFlowColors.secondaryContainer.withValues(alpha: 0.35)
      ..style = PaintingStyle.fill;

    final path = Path();
    path.moveTo(0, size.height * 0.4);
    path.cubicTo(
      size.width * 0.25, size.height * 0.15,
      size.width * 0.6, size.height * 0.7,
      size.width, size.height * 0.3,
    );
    path.lineTo(size.width, size.height);
    path.lineTo(0, size.height);
    path.close();

    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
