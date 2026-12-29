// lib/screens/auth/register_screen.dart
// AquaFlow Unit Registration (Stitch UI 2.0 Warm Porcelain)

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../config/theme_config.dart';
import '../../config/auth_config.dart';
import '../../providers/auth_provider.dart';
import '../../widgets/aquaflow_background.dart';

class RegisterScreen extends StatefulWidget {
  const RegisterScreen({super.key});

  @override
  State<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends State<RegisterScreen> {
  final _formKey = GlobalKey<FormState>();
  final _emailController = TextEditingController();
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();

  bool _obscurePassword = true;
  bool _obscureConfirmPassword = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<AuthProvider>().clearError();
    });
  }

  @override
  void dispose() {
    _emailController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    _confirmPasswordController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    FocusScope.of(context).unfocus();

    final email = _emailController.text.trim();
    final username = _usernameController.text.trim();
    final password = _passwordController.text;

    final auth = context.read<AuthProvider>();
    await auth.register(email, username, password);

    // On success AuthGate (underneath this pushed route) switches to the main
    // app, but this Register route stayed on top. Close it so the user lands
    // on the dashboard.
    if (!mounted) return;
    if (auth.status == AuthStatus.authenticated) {
      Navigator.of(context).popUntil((route) => route.isFirst);
    }
  }

  @override
  Widget build(BuildContext context) {
    final authProvider = context.watch<AuthProvider>();

    return Scaffold(
      backgroundColor: AquaFlowColors.background,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: AquaFlowColors.textPrimary),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      body: AquaFlowBackground(
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 12.0),
              child: Form(
                key: _formKey,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Brand Identity Logo Box
                    Center(
                      child: Container(
                        width: 64,
                        height: 64,
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(
                            color: AquaFlowColors.borderSubtle,
                            width: 1,
                          ),
                          boxShadow: const [
                            BoxShadow(
                              color: Color(0x0A0F1D23),
                              blurRadius: 10,
                              offset: Offset(0, 3),
                            ),
                          ],
                        ),
                        child: Center(
                          child: Image.asset(
                            'assets/images/logo.png',
                            width: 38,
                            height: 38,
                            fit: BoxFit.contain,
                            errorBuilder: (context, error, stackTrace) {
                              return const Icon(
                                Icons.water_drop_rounded,
                                size: 32,
                                color: AquaFlowColors.primaryContainer,
                              );
                            },
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),

                    // Title
                    Text(
                      'Create account',
                      textAlign: TextAlign.center,
                      style: GoogleFonts.bricolageGrotesque(
                        color: AquaFlowColors.textPrimary,
                        fontSize: 28,
                        fontWeight: FontWeight.w600,
                        letterSpacing: -0.5,
                      ),
                    ),
                    const SizedBox(height: 4),

                    // Subtitle
                    Text(
                      'Register to manage your water system',
                      textAlign: TextAlign.center,
                      style: GoogleFonts.dmSans(
                        color: AquaFlowColors.textSecondary,
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: 20),

                    // Error Alert Banner
                    if (authProvider.errorMessage != null) ...[
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: AquaFlowColors.errorContainer,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: AquaFlowColors.dangerRed.withValues(alpha: 0.3),
                            width: 1,
                          ),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Icon(Icons.error_outline, color: AquaFlowColors.error, size: 18),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                authProvider.errorMessage!,
                                style: GoogleFonts.dmSans(
                                  color: AquaFlowColors.onErrorContainer,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                    ],

                    // Glazed Porcelain Form Slab Card
                    Container(
                      padding: const EdgeInsets.all(22),
                      decoration: BoxDecoration(
                        color: AquaFlowColors.surfaceCard,
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(
                          color: AquaFlowColors.borderSubtle,
                          width: 1,
                        ),
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x080F1D23),
                            blurRadius: 16,
                            offset: Offset(0, 4),
                          ),
                        ],
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // Email
                          Text(
                            'Email Address',
                            style: GoogleFonts.dmSans(
                              color: AquaFlowColors.textSecondary,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 6),
                          TextFormField(
                            controller: _emailController,
                            keyboardType: TextInputType.emailAddress,
                            textInputAction: TextInputAction.next,
                            autocorrect: false,
                            autofillHints: const [AutofillHints.email],
                            style: GoogleFonts.dmSans(color: AquaFlowColors.textPrimary, fontSize: 14),
                            decoration: InputDecoration(
                              hintText: 'name@residence.com',
                              hintStyle: GoogleFonts.dmSans(color: AquaFlowColors.textMuted, fontSize: 14),
                              prefixIcon: const Icon(Icons.mail_outline, color: AquaFlowColors.textMuted, size: 20),
                              filled: true,
                              fillColor: AquaFlowColors.surfaceContainerLow,
                              contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(16),
                                borderSide: const BorderSide(color: AquaFlowColors.borderSubtle, width: 1),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(16),
                                borderSide: const BorderSide(color: AquaFlowColors.primaryContainer, width: 1.5),
                              ),
                            ),
                            validator: (val) {
                              if (val == null || val.trim().isEmpty) return 'Email is required';
                              // Firebase validates too; this just catches typos early.
                              // (The old pattern rejected valid TLDs like .company.)
                              if (!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]{2,}$').hasMatch(val.trim())) {
                                return 'Enter a valid email address';
                              }
                              return null;
                            },
                          ),
                          const SizedBox(height: 14),

                          // Username
                          Text(
                            'Username',
                            style: GoogleFonts.dmSans(
                              color: AquaFlowColors.textSecondary,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 6),
                          TextFormField(
                            controller: _usernameController,
                            textInputAction: TextInputAction.next,
                            autocorrect: false,
                            autofillHints: const [AutofillHints.newUsername],
                            style: GoogleFonts.dmSans(color: AquaFlowColors.textPrimary, fontSize: 14),
                            decoration: InputDecoration(
                              hintText: 'e.g. rooftop_admin',
                              hintStyle: GoogleFonts.dmSans(color: AquaFlowColors.textMuted, fontSize: 14),
                              prefixIcon: const Icon(Icons.person_outline, color: AquaFlowColors.textMuted, size: 20),
                              filled: true,
                              fillColor: AquaFlowColors.surfaceContainerLow,
                              contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(16),
                                borderSide: const BorderSide(color: AquaFlowColors.borderSubtle, width: 1),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(16),
                                borderSide: const BorderSide(color: AquaFlowColors.primaryContainer, width: 1.5),
                              ),
                            ),
                            validator: (val) {
                              if (val == null || val.trim().isEmpty) return 'Username is required';
                              final name = val.trim().toLowerCase();
                              if (name.length < 3 || name.length > 30) {
                                return 'Username must be 3-30 characters';
                              }
                              if (!AuthConfig.usernamePattern.hasMatch(name)) {
                                return 'Use letters, numbers, "_" or "." only';
                              }
                              return null;
                            },
                          ),
                          const SizedBox(height: 14),

                          // Password
                          Text(
                            'Password',
                            style: GoogleFonts.dmSans(
                              color: AquaFlowColors.textSecondary,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 6),
                          TextFormField(
                            controller: _passwordController,
                            obscureText: _obscurePassword,
                            textInputAction: TextInputAction.next,
                            autofillHints: const [AutofillHints.newPassword],
                            style: GoogleFonts.dmSans(color: AquaFlowColors.textPrimary, fontSize: 14),
                            decoration: InputDecoration(
                              hintText: 'Create strong passcode',
                              hintStyle: GoogleFonts.dmSans(color: AquaFlowColors.textMuted, fontSize: 14),
                              prefixIcon: const Icon(Icons.lock_outline, color: AquaFlowColors.textMuted, size: 20),
                              suffixIcon: IconButton(
                                icon: Icon(
                                  _obscurePassword ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                                  color: AquaFlowColors.textMuted,
                                  size: 20,
                                ),
                                onPressed: () => setState(() => _obscurePassword = !_obscurePassword),
                              ),
                              filled: true,
                              fillColor: AquaFlowColors.surfaceContainerLow,
                              contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(16),
                                borderSide: const BorderSide(color: AquaFlowColors.borderSubtle, width: 1),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(16),
                                borderSide: const BorderSide(color: AquaFlowColors.primaryContainer, width: 1.5),
                              ),
                            ),
                            validator: (val) {
                              if (val == null || val.isEmpty) return 'Password is required';
                              if (val.length < AuthConfig.minPasswordLength) {
                                return 'Password must be at least ${AuthConfig.minPasswordLength} characters';
                              }
                              return null;
                            },
                          ),
                          const SizedBox(height: 14),

                          // Confirm Password
                          Text(
                            'Confirm Password',
                            style: GoogleFonts.dmSans(
                              color: AquaFlowColors.textSecondary,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 6),
                          TextFormField(
                            controller: _confirmPasswordController,
                            obscureText: _obscureConfirmPassword,
                            textInputAction: TextInputAction.done,
                            onFieldSubmitted: (_) {
                              if (!context.read<AuthProvider>().isLoading) _submit();
                            },
                            style: GoogleFonts.dmSans(color: AquaFlowColors.textPrimary, fontSize: 14),
                            decoration: InputDecoration(
                              hintText: 'Re-enter passcode',
                              hintStyle: GoogleFonts.dmSans(color: AquaFlowColors.textMuted, fontSize: 14),
                              prefixIcon: const Icon(Icons.lock_clock_outlined, color: AquaFlowColors.textMuted, size: 20),
                              suffixIcon: IconButton(
                                icon: Icon(
                                  _obscureConfirmPassword ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                                  color: AquaFlowColors.textMuted,
                                  size: 20,
                                ),
                                onPressed: () => setState(() => _obscureConfirmPassword = !_obscureConfirmPassword),
                              ),
                              filled: true,
                              fillColor: AquaFlowColors.surfaceContainerLow,
                              contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(16),
                                borderSide: const BorderSide(color: AquaFlowColors.borderSubtle, width: 1),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(16),
                                borderSide: const BorderSide(color: AquaFlowColors.primaryContainer, width: 1.5),
                              ),
                            ),
                            validator: (val) {
                              if (val != _passwordController.text) return 'Passwords do not match';
                              return null;
                            },
                          ),
                          const SizedBox(height: 20),

                          // Submit Action Button
                          SizedBox(
                            height: 52,
                            child: ElevatedButton(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AquaFlowColors.primaryContainer,
                                foregroundColor: Colors.white,
                                elevation: 0,
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                              ),
                              onPressed: authProvider.isLoading ? null : _submit,
                              child: authProvider.isLoading
                                  ? const SizedBox(
                                      width: 22,
                                      height: 22,
                                      child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2.5),
                                    )
                                  : Text(
                                      'Register Account',
                                      style: GoogleFonts.dmSans(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                            ),
                          ),
                          const SizedBox(height: 16),

                          // Login Redirect
                          Wrap(
                            alignment: WrapAlignment.center,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 4,
                            children: [
                              Text(
                                'Already have an account?',
                                style: GoogleFonts.dmSans(
                                  color: AquaFlowColors.textSecondary,
                                  fontSize: 13,
                                ),
                              ),
                              GestureDetector(
                                onTap: () => Navigator.pop(context),
                                child: Text(
                                  'Login',
                                  style: GoogleFonts.dmSans(
                                    color: AquaFlowColors.primaryContainer,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
