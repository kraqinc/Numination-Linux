import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/auth_controller.dart';
import '../../core/env.dart';
import '../../core/error_messages.dart';
import '../widgets/numi_loading_animation.dart';
import 'confirm_age_screen.dart';
import 'create_acc.dart';
import 'home_screen.dart';

class AuthScreen extends ConsumerStatefulWidget {
  const AuthScreen({super.key});

  @override
  ConsumerState<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends ConsumerState<AuthScreen> {
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _emailFocus = FocusNode();
  final _passwordFocus = FocusNode();

  bool _passwordStep = false;
  bool _showEmailForm = false;
  bool _isLoading = false;
  bool _showPassword = false;
  bool _isSendingReset = false;
  String? _errorText;
  String? _successText;

  static const _ink = Color(0xFF101116);
  static const _navy = Color(0xFF1E2A4B);
  static const _muted = Color(0xFF7C8094);
  static const _line = Color(0xFFE2E4EE);

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    _emailFocus.dispose();
    _passwordFocus.dispose();
    super.dispose();
  }

  bool _isValidEmail(String email) =>
      RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]{2,}$').hasMatch(email.trim());

  void _continueWithEmail() {
    final email = _emailController.text.trim();
    if (!_isValidEmail(email)) {
      setState(() {
        _errorText = 'Ingresa un correo electrónico válido.';
        _successText = null;
      });
      return;
    }

    setState(() {
      _passwordStep = true;
      _errorText = null;
      _successText = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _passwordFocus.requestFocus();
    });
  }

  void _useAnotherEmail() {
    setState(() {
      _passwordStep = false;
      _passwordController.clear();
      _errorText = null;
      _successText = null;
      _showPassword = false;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _emailFocus.requestFocus();
    });
  }

  void _useEmailSignIn() {
    setState(() {
      _showEmailForm = true;
      _errorText = null;
      _successText = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _emailFocus.requestFocus();
    });
  }

  void _backToSignInOptions() {
    setState(() {
      _showEmailForm = false;
      _passwordStep = false;
      _emailController.clear();
      _passwordController.clear();
      _errorText = null;
      _successText = null;
      _showPassword = false;
    });
  }

  Future<void> _signInWithPassword() async {
    final email = _emailController.text.trim();
    final password = _passwordController.text;

    if (!_isValidEmail(email)) {
      setState(() => _errorText = 'Ingresa un correo electrónico válido.');
      return;
    }
    if (password.isEmpty) {
      setState(() => _errorText = 'Ingresa tu contraseña.');
      return;
    }

    setState(() {
      _isLoading = true;
      _errorText = null;
      _successText = null;
    });

    try {
      final client = Supabase.instance.client;
      await client.auth.signInWithPassword(email: email, password: password);

      if (client.auth.currentUser == null) {
        throw const AuthException('No se pudo crear la sesión.');
      }

      await ref.read(authControllerProvider.notifier).refresh();
      if (!mounted) return;

      final authState = ref.read(authControllerProvider);
      final isVerified =
          authState is AuthAuthenticated &&
          authState.ageConfirmed &&
          !authState.bannedUnderage;

      Navigator.of(context, rootNavigator: true).pushAndRemoveUntil(
        MaterialPageRoute<void>(
          builder: (_) =>
              isVerified ? const HomeScreen() : const ConfirmAgeScreen(),
        ),
        (route) => false,
      );
    } on AuthException catch (error) {
      if (!mounted) return;
      final message = error.message.toLowerCase();
      setState(() {
        if (message.contains('invalid login credentials') ||
            message.contains('invalid_credentials') ||
            message.contains('invalid email or password')) {
          _errorText = 'El correo o la contraseña no son correctos.';
        } else if (message.contains('email not confirmed') ||
            message.contains('email_not_confirmed')) {
          _errorText = 'Primero confirma tu correo electrónico.';
        } else {
          _errorText = AppErrorMessages.fromAuthError(error.message);
        }
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _errorText = AppErrorMessages.fromAuthError(error.toString());
      });
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _sendPasswordReset() async {
    if (_isLoading || _isSendingReset) return;
    final email = _emailController.text.trim();
    if (!_isValidEmail(email)) {
      setState(() => _errorText = 'Ingresa un correo válido primero.');
      return;
    }

    setState(() {
      _isSendingReset = true;
      _errorText = null;
      _successText = null;
    });
    try {
      await Supabase.instance.client.auth.resetPasswordForEmail(
        email,
        redirectTo: '${Env.authRedirectUrl}?flow=recovery',
      );
      if (!mounted) return;
      setState(() {
        _successText =
            'Te enviamos un enlace para restablecer la contraseña. Revisa tu correo.';
      });
    } on AuthException catch (error) {
      if (!mounted) return;
      setState(
        () => _errorText = AppErrorMessages.fromAuthError(error.message),
      );
    } catch (_) {
      if (!mounted) return;
      setState(
        () => _errorText = 'No se pudo enviar el enlace de recuperación.',
      );
    } finally {
      if (mounted) setState(() => _isSendingReset = false);
    }
  }

  Future<void> _onGoogleSignIn() async {
    if (_isLoading) return;
    setState(() {
      _isLoading = true;
      _errorText = null;
      _successText = null;
    });

    try {
      final usesSupabaseOAuth =
          kIsWeb ||
          defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.linux ||
          defaultTargetPlatform == TargetPlatform.windows;

      if (usesSupabaseOAuth) {
        final launched = await Supabase.instance.client.auth.signInWithOAuth(
          OAuthProvider.google,
          redirectTo: kIsWeb ? null : Env.authRedirectUrl,
          authScreenLaunchMode: kIsWeb
              ? LaunchMode.platformDefault
              : LaunchMode.externalApplication,
        );
        if (!launched) {
          throw StateError('No se pudo abrir la autenticación de Google.');
        }
        return;
      }

      if (Env.googleClientId.trim().isEmpty) {
        throw StateError(
          'Falta SUPABASE_AUTH_GOOGLE_CLIENT_ID en .env. Debe ser el Client ID web de Google.',
        );
      }

      final googleSignIn = GoogleSignIn.instance;
      await googleSignIn.signOut();
      final googleUser = await googleSignIn.authenticate();
      final idToken = googleUser.authentication.idToken;
      if (idToken == null || idToken.isEmpty) {
        throw StateError('Google no devolvió un ID token.');
      }

      final authorization = await googleUser.authorizationClient
          .authorizeScopes(const <String>['email', 'profile']);
      if (authorization.accessToken.isEmpty) {
        throw StateError('Google no devolvió un access token.');
      }

      final response = await Supabase.instance.client.auth.signInWithIdToken(
        provider: OAuthProvider.google,
        idToken: idToken,
        accessToken: authorization.accessToken,
      );
      final user = response.user ?? Supabase.instance.client.auth.currentUser;
      if (user == null) {
        throw StateError('Google autenticó, pero no se creó la sesión.');
      }

      if (!mounted) return;
      await ref.read(authControllerProvider.notifier).refresh();
    } on GoogleSignInException catch (error) {
      if (!mounted) return;

      final description = error.description?.trim();

      debugPrint(
        '[GOOGLE_AUTH] ${error.code}: '
        '${description == null || description.isEmpty ? "sin descripción" : description}',
      );

      if (error.code == GoogleSignInExceptionCode.canceled) return;

      setState(() {
        _errorText = AppErrorMessages.fromAuthError(
          description ?? error.toString(),
          fallback: AppErrorMessages.googleSignInFailed,
        );
      });
    } on AuthException catch (error) {
      if (!mounted) return;
      setState(
        () => _errorText = AppErrorMessages.fromAuthError(error.message),
      );
    } catch (error) {
      if (!mounted) return;
      setState(
        () => _errorText = AppErrorMessages.fromAuthError(error.toString()),
      );
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _onGithubSignIn() async {
    if (_isLoading) return;
    setState(() {
      _isLoading = true;
      _errorText = null;
      _successText = null;
    });
    try {
      final launched = await Supabase.instance.client.auth.signInWithOAuth(
        OAuthProvider.github,
        redirectTo: kIsWeb ? null : Env.authRedirectUrl,
        authScreenLaunchMode: kIsWeb
            ? LaunchMode.platformDefault
            : LaunchMode.externalApplication,
      );
      if (!launched) {
        throw StateError('No se pudo abrir la autenticación de GitHub.');
      }
    } on AuthException catch (error) {
      if (!mounted) return;
      setState(
        () => _errorText = AppErrorMessages.fromAuthError(error.message),
      );
    } catch (_) {
      if (!mounted) return;
      setState(() => _errorText = AppErrorMessages.githubSignInFailed);
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Widget _field({
    required TextEditingController controller,
    required FocusNode focusNode,
    required String hint,
    required IconData icon,
    required TextInputAction action,
    TextInputType? keyboardType,
    bool obscure = false,
    Widget? suffix,
    ValueChanged<String>? onSubmitted,
  }) {
    return SizedBox(
      height: 62,
      child: TextField(
        controller: controller,
        focusNode: focusNode,
        enabled: !_isLoading,
        obscureText: obscure,
        keyboardType: keyboardType,
        textInputAction: action,
        autocorrect: false,
        enableSuggestions: !obscure,
        onSubmitted: onSubmitted,
        cursorColor: _navy,
        style: const TextStyle(
          color: Color(0xFF14151A),
          fontSize: 15.5,
          fontWeight: FontWeight.w500,
        ),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: const TextStyle(
            color: Color(0xFF8B8FA3),
            fontSize: 15.5,
            fontWeight: FontWeight.w500,
          ),
          prefixIcon: Padding(
            padding: const EdgeInsets.only(left: 20, right: 13),
            child: Icon(icon, size: 21, color: const Color(0xFF1F2A4A)),
          ),
          prefixIconConstraints: const BoxConstraints(minWidth: 58),
          suffixIcon: suffix,
          filled: true,
          fillColor: Colors.white,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 18,
            vertical: 18,
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(40),
            borderSide: const BorderSide(color: _line),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(40),
            borderSide: const BorderSide(color: _navy, width: 1.2),
          ),
          disabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(40),
            borderSide: const BorderSide(color: _line),
          ),
        ),
      ),
    );
  }

  Widget _buildForm({required bool desktop}) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: SingleChildScrollView(
          padding: EdgeInsets.symmetric(
            horizontal: desktop ? 32 : 24,
            vertical: desktop ? 44 : 24,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const _NuminationMark(size: 42),
              const SizedBox(height: 28),
              Text(
                _showEmailForm
                    ? (_passwordStep
                          ? 'Te damos la bienvenida'
                          : 'Inicia sesión')
                    : 'Inicia sesión en\nNumination',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: _ink,
                  fontSize: desktop ? 30 : 27,
                  height: 1.16,
                  fontWeight: FontWeight.w600,
                  letterSpacing: -0.8,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                _showEmailForm && _passwordStep
                    ? _emailController.text.trim()
                    : 'Elige cómo quieres continuar',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: _muted,
                  fontSize: 15,
                  fontWeight: FontWeight.w400,
                ),
              ),
              const SizedBox(height: 32),
              if (!_showEmailForm) ...[
                _authOptionButton(
                  label: 'Continuar con Google',
                  icon: Image.asset(
                    'assets/images/google.png',
                    width: 20,
                    height: 20,
                  ),
                  onPressed: _onGoogleSignIn,
                  primary: !desktop,
                ),
                const SizedBox(height: 11),
                _authOptionButton(
                  label: 'Continuar con GitHub',
                  icon: Image.asset(
                    'assets/images/github.png',
                    width: 20,
                    height: 20,
                  ),
                  onPressed: _onGithubSignIn,
                ),
                const SizedBox(height: 11),
                _authOptionButton(
                  label: 'Usar correo electrónico',
                  icon: const Icon(Icons.mail_outline_rounded, size: 20),
                  onPressed: _useEmailSignIn,
                ),
              ] else if (!_passwordStep)
                _field(
                  controller: _emailController,
                  focusNode: _emailFocus,
                  hint: 'Correo electrónico',
                  icon: Icons.mail_outline_rounded,
                  keyboardType: TextInputType.emailAddress,
                  action: TextInputAction.continueAction,
                  onSubmitted: (_) => _continueWithEmail(),
                )
              else ...[
                _field(
                  controller: _passwordController,
                  focusNode: _passwordFocus,
                  hint: 'Contraseña',
                  icon: Icons.lock_outline_rounded,
                  obscure: !_showPassword,
                  action: TextInputAction.done,
                  onSubmitted: (_) => _signInWithPassword(),
                  suffix: IconButton(
                    tooltip: _showPassword
                        ? 'Ocultar contraseña'
                        : 'Mostrar contraseña',
                    onPressed: () =>
                        setState(() => _showPassword = !_showPassword),
                    icon: Icon(
                      _showPassword
                          ? Icons.visibility_off_outlined
                          : Icons.visibility_outlined,
                      color: const Color(0xFF8B8FA3),
                    ),
                  ),
                ),
              ],
              if (_errorText != null) ...[
                const SizedBox(height: 10),
                Text(
                  _errorText!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Color(0xFFCE3434),
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
              if (_successText != null) ...[
                const SizedBox(height: 10),
                Text(
                  _successText!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: _navy,
                    fontSize: 13,
                    height: 1.4,
                  ),
                ),
              ],
              if (_showEmailForm) ...[
                const SizedBox(height: 16),
                SizedBox(
                  height: 54,
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: _isLoading
                        ? null
                        : (_passwordStep
                              ? _signInWithPassword
                              : _continueWithEmail),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF191A1B),
                      foregroundColor: Colors.white,
                      disabledBackgroundColor: const Color(0xFF777777),
                      elevation: 0,
                      shape: const StadiumBorder(),
                    ),
                    child: _isLoading
                        ? const SizedBox(
                            width: 22,
                            height: 22,
                            child: NumiLoadingAnimation(),
                          )
                        : const Text(
                            'Continuar',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                  ),
                ),
                if (!_passwordStep) ...[
                  const SizedBox(height: 12),
                  TextButton(
                    onPressed: _isLoading ? null : _backToSignInOptions,
                    child: const Text('Otras opciones de inicio de sesión'),
                  ),
                ],
                if (_passwordStep) ...[
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: _isLoading ? null : _useAnotherEmail,
                      style: TextButton.styleFrom(
                        foregroundColor: _muted,
                        padding: const EdgeInsets.only(top: 8, left: 2),
                        visualDensity: VisualDensity.compact,
                      ),
                      icon: const Icon(Icons.arrow_back_rounded, size: 15),
                      label: const Text('Usar otro correo'),
                    ),
                  ),
                  const SizedBox(height: 2),
                  TextButton(
                    onPressed: _isLoading || _isSendingReset
                        ? null
                        : _sendPasswordReset,
                    child: Text(
                      _isSendingReset
                          ? 'Enviando enlace...'
                          : '¿Olvidaste tu contraseña?',
                      style: const TextStyle(
                        color: _muted,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ],
              const SizedBox(height: 28),
              Wrap(
                alignment: WrapAlignment.center,
                children: [
                  const Text(
                    '¿No tienes una cuenta? ',
                    style: TextStyle(color: Color(0xFF6F7387), fontSize: 14),
                  ),
                  GestureDetector(
                    onTap: _isLoading
                        ? null
                        : () => Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => const CreateAccountScreen(),
                            ),
                          ),
                    child: const Text(
                      'Regístrate',
                      style: TextStyle(
                        color: _ink,
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                        decoration: TextDecoration.underline,
                        decorationThickness: 1.4,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 26),
              const Text(
                'Al continuar, aceptas los Términos de uso y la Política de privacidad de Numination.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Color(0xFF85899C),
                  fontSize: 11,
                  height: 1.45,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDesktopLayout() {
    return Row(
      children: [
        Expanded(
          flex: 5,
          child: Container(
            color: const Color(0xFFFCFCFB),
            decoration: const BoxDecoration(
              border: Border(
                right: BorderSide(color: Color(0xFFE7E9EE), width: 1),
              ),
            ),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: _buildForm(desktop: true),
              ),
            ),
          ),
        ),
        Expanded(
          flex: 7,
          child: _buildDesktopShowcase(),
        ),
      ],
    );
  }

  Widget _buildDesktopShowcase() {
    return Container(
      color: const Color(0xFFF2F5F9),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            top: -105,
            right: -85,
            child: Container(
              width: 330,
              height: 330,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: const Color(0xFFDAE7F7).withValues(alpha: 0.62),
              ),
            ),
          ),
          Positioned(
            bottom: -130,
            left: -100,
            child: Container(
              width: 360,
              height: 360,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: const Color(0xFFE1EAF5).withValues(alpha: 0.8),
              ),
            ),
          ),
          Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(
                horizontal: 52,
                vertical: 42,
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 700),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.82),
                        borderRadius: BorderRadius.circular(30),
                        border: Border.all(color: const Color(0xFFDCE4EF)),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.auto_awesome_rounded,
                            size: 15,
                            color: Color(0xFF315F9D),
                          ),
                          SizedBox(width: 8),
                          Text(
                            'TU ESPACIO DE INTELIGENCIA ARTIFICIAL',
                            style: TextStyle(
                              color: Color(0xFF53647B),
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 1.0,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 26),
                    const Text(
                      'Tus ideas,\nhechas realidad.',
                      style: TextStyle(
                        color: Color(0xFF171C26),
                        fontFamily: 'serif',
                        fontSize: 51,
                        height: 1.05,
                        fontWeight: FontWeight.w500,
                        letterSpacing: -1.6,
                      ),
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      'Piensa, crea y construye en un solo lugar. '
                      'Conversa con Numi o convierte tus ideas en proyectos con Coder.',
                      style: TextStyle(
                        color: Color(0xFF687487),
                        fontSize: 15,
                        height: 1.65,
                      ),
                    ),
                    const SizedBox(height: 38),
                    _buildDesktopProductPreview(),
                    const SizedBox(height: 24),
                    const Wrap(
                      spacing: 22,
                      runSpacing: 12,
                      children: [
                        _AuthFeatureLabel(
                          icon: Icons.chat_bubble_outline_rounded,
                          label: 'Chat IA',
                        ),
                        _AuthFeatureLabel(
                          icon: Icons.code_rounded,
                          label: 'Coder',
                        ),
                        _AuthFeatureLabel(
                          icon: Icons.graphic_eq_rounded,
                          label: 'Numi Voice',
                        ),
                      ],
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

  Widget _buildDesktopProductPreview() {
    return SizedBox(
      height: 340,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            left: 0,
            top: 0,
            right: 66,
            bottom: 34,
            child: Container(
              decoration: BoxDecoration(
                color: const Color(0xFFFEFEFD),
                borderRadius: BorderRadius.circular(21),
                border: Border.all(color: const Color(0xFFE1E6ED)),
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFF27384E).withValues(alpha: 0.09),
                    blurRadius: 34,
                    offset: const Offset(0, 16),
                  ),
                ],
              ),
              child: Column(
                children: [
                  Container(
                    height: 43,
                    padding: const EdgeInsets.symmetric(horizontal: 15),
                    decoration: const BoxDecoration(
                      border: Border(
                        bottom: BorderSide(color: Color(0xFFE9ECF1)),
                      ),
                    ),
                    child: Row(
                      children: [
                        _windowDot(const Color(0xFFE58A86)),
                        const SizedBox(width: 6),
                        _windowDot(const Color(0xFFE8C276)),
                        const SizedBox(width: 6),
                        _windowDot(const Color(0xFF8CC6A1)),
                        const SizedBox(width: 14),
                        const Text(
                          'Numination · Chat',
                          style: TextStyle(
                            color: Color(0xFF7B8492),
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const Spacer(),
                        const Icon(
                          Icons.tune_rounded,
                          size: 16,
                          color: Color(0xFF8792A1),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(22, 19, 22, 17),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Row(
                            children: [
                              Icon(
                                Icons.auto_awesome_rounded,
                                size: 17,
                                color: Color(0xFF4778B5),
                              ),
                              SizedBox(width: 8),
                              Text(
                                'Numination',
                                style: TextStyle(
                                  color: Color(0xFF253247),
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 16),
                          Align(
                            alignment: Alignment.centerRight,
                            child: Container(
                              constraints: const BoxConstraints(maxWidth: 290),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 11,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xFFEAF1FA),
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: const Text(
                                'Ayúdame a convertir esta idea en un producto.',
                                style: TextStyle(
                                  color: Color(0xFF34445A),
                                  fontSize: 11,
                                  height: 1.45,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 17),
                          const Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              CircleAvatar(
                                radius: 13,
                                backgroundColor: Color(0xFFE8EEF7),
                                child: Icon(
                                  Icons.auto_awesome_rounded,
                                  size: 14,
                                  color: Color(0xFF4778B5),
                                ),
                              ),
                              SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  'Vamos a darle estructura. Primero definimos la experiencia y después construimos cada parte.',
                                  style: TextStyle(
                                    color: Color(0xFF394657),
                                    fontSize: 11,
                                    height: 1.6,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const Spacer(),
                          Container(
                            height: 40,
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: const Color(0xFFE3E7ED),
                              ),
                            ),
                            child: const Row(
                              children: [
                                Icon(
                                  Icons.add_rounded,
                                  size: 18,
                                  color: Color(0xFF8792A1),
                                ),
                                SizedBox(width: 10),
                                Text(
                                  'Escribe tu siguiente idea...',
                                  style: TextStyle(
                                    color: Color(0xFF9AA2AD),
                                    fontSize: 10,
                                  ),
                                ),
                                Spacer(),
                                Icon(
                                  Icons.graphic_eq_rounded,
                                  size: 17,
                                  color: Color(0xFF547DAF),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Positioned(
            right: 0,
            bottom: 0,
            child: Container(
              width: 228,
              height: 142,
              padding: const EdgeInsets.all(15),
              decoration: BoxDecoration(
                color: const Color(0xFF202B3B),
                borderRadius: BorderRadius.circular(17),
                border: Border.all(color: const Color(0xFF344258)),
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFF26374D).withValues(alpha: 0.2),
                    blurRadius: 28,
                    offset: const Offset(0, 10),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(
                    children: [
                      Icon(
                        Icons.code_rounded,
                        color: Color(0xFFB7D3F2),
                        size: 15,
                      ),
                      SizedBox(width: 7),
                      Text(
                        'Coder · app.dart',
                        style: TextStyle(
                          color: Color(0xFFE5EDF8),
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Spacer(),
                      Icon(
                        Icons.more_horiz_rounded,
                        color: Color(0xFF9EADC1),
                        size: 16,
                      ),
                    ],
                  ),
                  const SizedBox(height: 17),
                  _codePreviewLine(0.72, const Color(0xFF8FB7E7)),
                  const SizedBox(height: 8),
                  Padding(
                    padding: const EdgeInsets.only(left: 17),
                    child: _codePreviewLine(0.84, const Color(0xFF83C9B5)),
                  ),
                  const SizedBox(height: 8),
                  Padding(
                    padding: const EdgeInsets.only(left: 17),
                    child: _codePreviewLine(0.56, const Color(0xFFC3B5E8)),
                  ),
                  const SizedBox(height: 8),
                  _codePreviewLine(0.42, const Color(0xFF8FB7E7)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _windowDot(Color color) => Container(
    width: 8,
    height: 8,
    decoration: BoxDecoration(color: color, shape: BoxShape.circle),
  );

  Widget _codePreviewLine(double widthFactor, Color color) => FractionallySizedBox(
    widthFactor: widthFactor,
    alignment: Alignment.centerLeft,
    child: Container(
      height: 5,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.78),
        borderRadius: BorderRadius.circular(8),
      ),
    ),
  );

  Widget _authOptionButton({
    required Widget icon,
    required String label,
    required VoidCallback onPressed,
    bool primary = false,
  }) {
    return SizedBox(
      height: 52,
      width: double.infinity,
      child: OutlinedButton(
        onPressed: _isLoading ? null : onPressed,
        style: OutlinedButton.styleFrom(
          backgroundColor: primary ? const Color(0xFF191A1B) : Colors.white,
          foregroundColor: primary ? Colors.white : _ink,
          side: BorderSide(
            color: primary ? const Color(0xFF191A1B) : const Color(0xFFE1E1E1),
          ),
          shape: const StadiumBorder(),
          padding: const EdgeInsets.symmetric(horizontal: 18),
        ),
        child: Row(
          children: [
            SizedBox(width: 22, height: 22, child: icon),
            Expanded(
              child: Text(
                label,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            const SizedBox(width: 22),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      body: LayoutBuilder(
        builder: (context, constraints) {
          final desktop =
              constraints.maxWidth >= 960 && constraints.maxHeight >= 620;
          return SafeArea(
            child: SizedBox.expand(
              child: desktop
                  ? _buildDesktopLayout()
                  : _buildForm(desktop: false),
            ),
          );
        },
      ),
    );
  }
}

class _AuthFeatureLabel extends StatelessWidget {
  const _AuthFeatureLabel({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 16, color: const Color(0xFF547DAF)),
        const SizedBox(width: 7),
        Text(
          label,
          style: const TextStyle(
            color: Color(0xFF667487),
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

class _NuminationMark extends StatelessWidget {
  const _NuminationMark({required this.size});

  final double size;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.square(size),
      painter: _NuminationMarkPainter(),
    );
  }
}

class _NuminationMarkPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 40, size.height / 40);

    final navy = Paint()
      ..color = const Color(0xFF202744)
      ..style = PaintingStyle.fill;

    final violet = Paint()
      ..shader = const LinearGradient(
        colors: [Color(0xFF4438CE), Color(0xFF8060FF)],
      ).createShader(const Rect.fromLTWH(0, 0, 40, 40));

    final left = Path()
      ..moveTo(3, 7)
      ..quadraticBezierTo(3, 1, 9, 1)
      ..quadraticBezierTo(12, 1, 15, 5)
      ..lineTo(35, 23)
      ..lineTo(35, 33)
      ..quadraticBezierTo(35, 39, 29, 39)
      ..lineTo(7, 20)
      ..lineTo(7, 10)
      ..close();

    final right = Path()
      ..moveTo(35, 7)
      ..lineTo(35, 29)
      ..quadraticBezierTo(35, 37, 28, 37)
      ..lineTo(19, 29)
      ..lineTo(27, 22)
      ..lineTo(29, 24)
      ..lineTo(29, 8)
      ..close();

    canvas.drawPath(left, navy);
    canvas.drawPath(right, violet);
    canvas.drawCircle(
      const Offset(32, 5),
      3,
      Paint()..color = const Color(0xFF8060FF),
    );

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _NuminationMarkPainter oldDelegate) => false;
}
