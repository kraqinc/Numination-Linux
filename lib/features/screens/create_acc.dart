import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:numination/core/env.dart';
import 'package:url_launcher/url_launcher.dart';

import 'open_mail_screen.dart';
import '../widgets/numi_loading_animation.dart';

class CreateAccountScreen extends StatefulWidget {
  const CreateAccountScreen({super.key});

  @override
  State<CreateAccountScreen> createState() => _CreateAccountScreenState();
}

class _CreateAccountScreenState extends State<CreateAccountScreen> {
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();

  bool _obscurePassword = true;
  bool _isLoading = false;
  String? _errorText;

  static const _background = Color(0xFF101010);
  static const _surface = Color(0xFF202020);
  static const _surfaceHover = Color(0xFF2D2D2D);
  static const _border = Color(0xFF343434);
  static const _text = Color(0xFFF2F2F2);
  static const _muted = Color(0xFF929292);
  static const _purple = Color(0xFF9362E8);
  static const _cream = Color(0xFFF3F0E9);
  static const _error = Color(0xFFFF8888);

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  bool _isValidEmail(String email) {
    return RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]{2,}$').hasMatch(email.trim());
  }

  Future<void> _onCreateAccount() async {
    final email = _emailController.text.trim();
    final password = _passwordController.text;

    if (!_isValidEmail(email)) {
      setState(() => _errorText = 'Enter a valid email address.');
      return;
    }

    if (password.length < 8) {
      setState(() => _errorText = 'Your password must be at least 8 characters.');
      return;
    }

    setState(() {
      _isLoading = true;
      _errorText = null;
    });

    try {
      final response = await Supabase.instance.client.auth.signUp(
        email: email,
        password: password,
        emailRedirectTo: Env.authRedirectUrl,
        data: const {'numination_email_pending': true},
      );

      if (!mounted) return;

      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute<void>(
          builder: (_) => OpenMailScreen(email: response.user?.email ?? email),
        ),
        (route) => false,
      );
    } on AuthException catch (error) {
      if (!mounted) return;
      setState(() => _errorText = error.message);
    } catch (_) {
      if (!mounted) return;
      setState(() => _errorText = 'Something went wrong. Please try again.');
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _signInWithOAuth(OAuthProvider provider) async {
    if (_isLoading) return;

    setState(() {
      _isLoading = true;
      _errorText = null;
    });

    try {
      final launched = await Supabase.instance.client.auth.signInWithOAuth(
        provider,
        redirectTo: Env.authRedirectUrl,
        authScreenLaunchMode: LaunchMode.externalApplication,
      );

      if (!launched) {
        throw StateError('Could not open the authentication provider.');
      }
    } on AuthException catch (error) {
      if (!mounted) return;
      setState(() => _errorText = error.message);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _errorText = provider == OAuthProvider.google
            ? 'Google sign-in could not be started.'
            : 'GitHub sign-in could not be started.';
      });
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Widget _buildBrand() {
    return RichText(
      text: const TextSpan(
        style: TextStyle(
          fontSize: 52,
          height: 1,
          fontWeight: FontWeight.w700,
          letterSpacing: -2.2,
        ),
        children: [
          TextSpan(
            text: 'Numi',
            style: TextStyle(color: _text),
          ),
          TextSpan(
            text: 'nation',
            style: TextStyle(color: _purple),
          ),
        ],
      ),
    );
  }

  Widget _buildField({
    required String label,
    required TextEditingController controller,
    required String hint,
    required TextInputAction action,
    TextInputType? keyboardType,
    bool password = false,
    ValueChanged<String>? onSubmitted,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
            color: _muted,
            fontSize: 13,
            fontWeight: FontWeight.w500,
          ),
        ),
        const SizedBox(height: 7),
        SizedBox(
          height: 50,
          child: TextField(
            controller: controller,
            enabled: !_isLoading,
            obscureText: password && _obscurePassword,
            keyboardType: keyboardType,
            textInputAction: action,
            onSubmitted: onSubmitted,
            autocorrect: false,
            enableSuggestions: !password,
            style: const TextStyle(
              color: _text,
              fontSize: 15,
              fontWeight: FontWeight.w400,
            ),
            cursorColor: _purple,
            decoration: InputDecoration(
              hintText: hint,
              hintStyle: const TextStyle(
                color: Color(0xFF777777),
                fontSize: 14,
              ),
              filled: true,
              fillColor: _surface,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 14,
              ),
              suffixIcon: password
                  ? IconButton(
                      tooltip: _obscurePassword ? 'Show password' : 'Hide password',
                      onPressed: _isLoading
                          ? null
                          : () => setState(
                                () => _obscurePassword = !_obscurePassword,
                              ),
                      icon: Icon(
                        _obscurePassword
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                        color: _muted,
                        size: 20,
                      ),
                    )
                  : null,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(11),
                borderSide: const BorderSide(color: _border),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(11),
                borderSide: const BorderSide(color: _border),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(11),
                borderSide: const BorderSide(color: _purple, width: 1.2),
              ),
              disabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(11),
                borderSide: const BorderSide(color: _border),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildPrimaryButton() {
    return SizedBox(
      height: 47,
      width: double.infinity,
      child: ElevatedButton(
        onPressed: _isLoading ? null : _onCreateAccount,
        style: ElevatedButton.styleFrom(
          backgroundColor: _cream,
          foregroundColor: const Color(0xFF171717),
          disabledBackgroundColor: const Color(0xFFB9B6B0),
          disabledForegroundColor: const Color(0xFF171717),
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
        ),
        child: _isLoading
            ? const SizedBox(
                width: 21,
                height: 21,
                child: NumiLoadingAnimation(),
              )
            : const Text(
                'Create Account',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
      ),
    );
  }

  Widget _buildProviderButton({
    required String label,
    required String asset,
    required OAuthProvider provider,
  }) {
    return SizedBox(
      height: 46,
      width: double.infinity,
      child: OutlinedButton(
        onPressed: _isLoading ? null : () => _signInWithOAuth(provider),
        style: OutlinedButton.styleFrom(
          backgroundColor: _surfaceHover,
          foregroundColor: _text,
          side: const BorderSide(color: _border),
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Image.asset(asset, width: 20, height: 20),
            const SizedBox(width: 11),
            Text(
              label,
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDivider() {
    return Row(
      children: [
        const Expanded(child: Divider(color: _border, height: 1)),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 16),
          child: Text(
            'or',
            style: TextStyle(color: _muted, fontSize: 13),
          ),
        ),
        const Expanded(child: Divider(color: _border, height: 1)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _background,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final horizontalPadding = constraints.maxWidth < 520 ? 24.0 : 40.0;
            final brandSize = constraints.maxWidth < 520 ? 34.0 : 52.0;

            return Stack(
              children: [
                Positioned(
                  top: constraints.maxWidth < 520 ? 20 : 24,
                  left: constraints.maxWidth < 520 ? 20 : 16,
                  child: DefaultTextStyle(
                    style: TextStyle(fontSize: brandSize),
                    child: _buildBrand(),
                  ),
                ),
                Center(
                  child: SingleChildScrollView(
                    padding: EdgeInsets.fromLTRB(
                      horizontalPadding,
                      constraints.maxWidth < 520 ? 112 : 90,
                      horizontalPadding,
                      34,
                    ),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 414),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Text(
                            'Create a Numination account',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: _text,
                              fontSize: 26,
                              fontWeight: FontWeight.w500,
                              letterSpacing: -0.45,
                            ),
                          ),
                          const SizedBox(height: 34),
                          _buildField(
                            label: 'Email',
                            controller: _emailController,
                            hint: '',
                            keyboardType: TextInputType.emailAddress,
                            action: TextInputAction.next,
                          ),
                          const SizedBox(height: 34),
                          _buildField(
                            label: 'Password',
                            controller: _passwordController,
                            hint: '',
                            password: true,
                            action: TextInputAction.done,
                            onSubmitted: (_) => _onCreateAccount(),
                          ),
                          if (_errorText != null) ...[
                            const SizedBox(height: 13),
                            Text(
                              _errorText!,
                              textAlign: TextAlign.left,
                              style: const TextStyle(
                                color: _error,
                                fontSize: 13,
                                height: 1.35,
                              ),
                            ),
                          ],
                          const SizedBox(height: 30),
                          _buildPrimaryButton(),
                          const SizedBox(height: 35),
                          _buildDivider(),
                          const SizedBox(height: 30),
                          _buildProviderButton(
                            label: 'Continue with Google',
                            asset: 'assets/images/google.png',
                            provider: OAuthProvider.google,
                          ),
                          const SizedBox(height: 11),
                          _buildProviderButton(
                            label: 'Continue with GitHub',
                            asset: 'assets/images/github.png',
                            provider: OAuthProvider.github,
                          ),
                          const SizedBox(height: 34),
                          Center(
                            child: Wrap(
                              alignment: WrapAlignment.center,
                              children: [
                                const Text(
                                  'Already have an account? ',
                                  style: TextStyle(
                                    color: _muted,
                                    fontSize: 14,
                                  ),
                                ),
                                GestureDetector(
                                  onTap: _isLoading
                                      ? null
                                      : () => Navigator.of(context).maybePop(),
                                  child: const Text(
                                    'Log in',
                                    style: TextStyle(
                                      color: _purple,
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
