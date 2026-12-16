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
          flex: 6,
          child: _buildDesktopShowcase(),
        ),
        Expanded(
          flex: 5,
          child: Container(
            color: const Color(0xFF11161D),
            alignment: Alignment.center,
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 42, vertical: 30),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 390),
                child: _buildDesktopForm(),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildDesktopShowcase() {
    return Container(
      color: const Color(0xFF0A0D11),
      child: Stack(
        children: [
          Positioned(
            right: -160,
            top: -200,
            child: Container(
              width: 520,
              height: 520,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: const Color(0xFF4C8DFF).withValues(alpha: 0.10),
                  width: 1,
                ),
              ),
            ),
          ),
          Positioned(
            right: -60,
            bottom: -300,
            child: Container(
              width: 600,
              height: 600,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: const Color(0xFF4C8DFF).withValues(alpha: 0.07),
                  width: 1,
                ),
              ),
            ),
          ),
          SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(54, 38, 48, 34),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 760),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Image.asset(
                            'assets/images/logo/logo_n.png',
                            width: 34,
                            height: 34,
                            fit: BoxFit.contain,
                          ),
                          const SizedBox(width: 12),
                          const Text(
                            'Numination',
                            style: TextStyle(
                              color: Color(0xFFF4F6FA),
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.4,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 74),
                      const Text(
                        'Piensa. Construye.\nLleva tus ideas más lejos.',
                        style: TextStyle(
                          color: Color(0xFFF4F6FA),
                          fontSize: 42,
                          height: 1.08,
                          fontWeight: FontWeight.w650,
                          letterSpacing: -1.8,
                        ),
                      ),
                      const SizedBox(height: 18),
                      const ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: 510),
                        child: Text(
                          'Un espacio de trabajo para conversar, crear y desarrollar proyectos con inteligencia artificial. Todo conectado, sin perder el contexto.',
                          style: TextStyle(
                            color: Color(0xFF9AA4B2),
                            fontSize: 15,
                            height: 1.65,
                          ),
                        ),
                      ),
                      const SizedBox(height: 34),
                      _buildDesktopProductPreview(),
                      const SizedBox(height: 30),
                      const Wrap(
                        spacing: 20,
                        runSpacing: 12,
                        children: [
                          _AuthFeatureLabel(
                            icon: Icons.chat_bubble_outline_rounded,
                            label: 'Chat',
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
                      const SizedBox(height: 28),
                      const Text(
                        'TU ESPACIO DE TRABAJO CON IA',
                        style: TextStyle(
                          color: Color(0xFF657184),
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.4,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDesktopProductPreview() {
    const border = Color(0xFF29313D);
    const muted = Color(0xFF8F9AAA);
    const foreground = Color(0xFFE8EDF5);
    const accent = Color(0xFF4C8DFF);

    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF11161D),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: border),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.22),
            blurRadius: 36,
            offset: const Offset(0, 18),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          Container(
            height: 38,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: const BoxDecoration(
              color: Color(0xFF141A22),
              border: Border(bottom: BorderSide(color: border)),
            ),
            child: Row(
              children: [
                _windowDot(const Color(0xFF657184)),
                const SizedBox(width: 6),
                _windowDot(const Color(0xFF657184)),
                const SizedBox(width: 6),
                _windowDot(const Color(0xFF657184)),
                const SizedBox(width: 14),
                const Text(
                  'Numination  /  Workspace',
                  style: TextStyle(
                    color: muted,
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const Spacer(),
                const Icon(LucideIcons.panelLeft, size: 14, color: muted),
                const SizedBox(width: 10),
                const Icon(LucideIcons.moreHorizontal, size: 14, color: muted),
              ],
            ),
          ),
          SizedBox(
            height: 218,
            child: Row(
              children: [
                Container(
                  width: 76,
                  color: const Color(0xFF0D1117),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Column(
                    children: [
                      Container(
                        width: 28,
                        height: 28,
                        decoration: BoxDecoration(
                          color: accent.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Icon(LucideIcons.messageSquare, size: 15, color: accent),
                      ),
                      const SizedBox(height: 14),
                      const Icon(LucideIcons.code2, size: 16, color: muted),
                      const SizedBox(height: 14),
                      const Icon(LucideIcons.folder, size: 16, color: muted),
                      const Spacer(),
                      const Icon(LucideIcons.settings2, size: 16, color: muted),
                    ],
                  ),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(18, 15, 16, 13),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Chat',
                          style: TextStyle(
                            color: foreground,
                            fontSize: 12,
                            fontWeight: FontWeight.w650,
                          ),
                        ),
                        const SizedBox(height: 13),
                        Container(
                          padding: const EdgeInsets.all(11),
                          decoration: BoxDecoration(
                            color: const Color(0xFF1B222C),
                            borderRadius: BorderRadius.circular(9),
                          ),
                          child: const Text(
                            'Ayúdame a organizar el siguiente proyecto.',
                            style: TextStyle(color: foreground, fontSize: 10, height: 1.4),
                          ),
                        ),
                        const SizedBox(height: 10),
                        const Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(LucideIcons.sparkles, color: accent, size: 15),
                            SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Vamos a dividirlo en tareas claras y mantener el contexto del proyecto.',
                                style: TextStyle(color: muted, fontSize: 10, height: 1.5),
                              ),
                            ),
                          ],
                        ),
                        const Spacer(),
                        Container(
                          height: 33,
                          decoration: BoxDecoration(
                            color: const Color(0xFF171E27),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: border),
                          ),
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          child: const Row(
                            children: [
                              Expanded(
                                child: Text(
                                  'Escribe un mensaje...',
                                  style: TextStyle(color: muted, fontSize: 9),
                                ),
                              ),
                              Icon(LucideIcons.plus, color: muted, size: 14),
                              SizedBox(width: 9),
                              Icon(LucideIcons.arrowUp, color: accent, size: 14),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Container(
                  width: 156,
                  decoration: const BoxDecoration(
                    color: Color(0xFF0F141B),
                    border: Border(left: BorderSide(color: border)),
                  ),
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'ACTIVIDAD',
                        style: TextStyle(
                          color: muted,
                          fontSize: 8,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.0,
                        ),
                      ),
                      const SizedBox(height: 12),
                      _previewActivity('Contexto leído', true),
                      _previewActivity('Plan preparado', true),
                      _previewActivity('Cambios listos', false),
                      const Spacer(),
                      Container(
                        height: 27,
                        decoration: BoxDecoration(
                          color: accent.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(7),
                          border: Border.all(color: accent.withValues(alpha: 0.22)),
                        ),
                        alignment: Alignment.center,
                        child: const Text(
                          'Revisar cambios',
                          style: TextStyle(color: accent, fontSize: 8, fontWeight: FontWeight.w700),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _previewActivity(String label, bool complete) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            complete ? LucideIcons.checkCircle2 : LucideIcons.circle,
            color: complete ? const Color(0xFF4C8DFF) : const Color(0xFF657184),
            size: 12,
          ),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              label,
              style: const TextStyle(
                color: Color(0xFF9AA4B2),
                fontSize: 8,
                height: 1.3,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDesktopForm() {
    const foreground = Color(0xFFF4F6FA);
    const muted = Color(0xFF9AA4B2);
    const line = Color(0xFF2A3442);
    const accent = Color(0xFF4C8DFF);
    const field = Color(0xFF171E27);

    Widget providerButton({
      required String label,
      required Widget icon,
      required VoidCallback onPressed,
      bool primary = false,
    }) {
      return SizedBox(
        height: 46,
        width: double.infinity,
        child: OutlinedButton(
          onPressed: _isLoading ? null : onPressed,
          style: OutlinedButton.styleFrom(
            backgroundColor: primary ? const Color(0xFF1C2634) : field,
            foregroundColor: foreground,
            side: BorderSide(color: primary ? accent.withValues(alpha: 0.55) : line),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
            padding: const EdgeInsets.symmetric(horizontal: 15),
          ),
          child: Row(
            children: [
              SizedBox(width: 21, height: 21, child: icon),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  label,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                ),
              ),
              const SizedBox(width: 21),
            ],
          ),
        ),
      );
    }

    Widget field({
      required TextEditingController controller,
      required FocusNode focusNode,
      required String hint,
      required IconData icon,
      TextInputType? keyboardType,
      TextInputAction? action,
      bool obscure = false,
      Widget? suffix,
      ValueChanged<String>? onSubmitted,
    }) {
      return TextField(
        controller: controller,
        focusNode: focusNode,
        keyboardType: keyboardType,
        textInputAction: action,
        obscureText: obscure,
        onSubmitted: onSubmitted,
        enabled: !_isLoading,
        style: const TextStyle(color: foreground, fontSize: 14),
        cursorColor: accent,
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: const TextStyle(color: muted, fontSize: 13),
          prefixIcon: Icon(icon, size: 18, color: muted),
          suffixIcon: suffix,
          filled: true,
          fillColor: field,
          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(11),
            borderSide: const BorderSide(color: line),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(11),
            borderSide: const BorderSide(color: line),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(11),
            borderSide: const BorderSide(color: accent, width: 1.2),
          ),
        ),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: Image.asset(
            'assets/images/logo/logo_n.png',
            width: 42,
            height: 42,
            fit: BoxFit.contain,
          ),
        ),
        const SizedBox(height: 25),
        Text(
          _passwordStep
              ? 'Te damos la bienvenida'
              : _showEmailForm
                  ? 'Inicia sesión con correo'
                  : 'Inicia sesión',
          textAlign: TextAlign.center,
          style: const TextStyle(
            color: foreground,
            fontSize: 27,
            fontWeight: FontWeight.w650,
            letterSpacing: -0.85,
          ),
        ),
        const SizedBox(height: 9),
        Text(
          _passwordStep
              ? _emailController.text.trim()
              : 'Continúa con tu cuenta de Numination',
          textAlign: TextAlign.center,
          style: const TextStyle(color: muted, fontSize: 13, height: 1.5),
        ),
        const SizedBox(height: 28),
        if (!_showEmailForm) ...[
          providerButton(
            label: 'Continuar con Google',
            icon: Image.asset('assets/images/google.png', width: 20, height: 20),
            onPressed: _onGoogleSignIn,
            primary: true,
          ),
          const SizedBox(height: 10),
          providerButton(
            label: 'Continuar con GitHub',
            icon: Image.asset('assets/images/github.png', width: 20, height: 20),
            onPressed: _onGithubSignIn,
          ),
          const SizedBox(height: 10),
          providerButton(
            label: 'Usar correo electrónico',
            icon: const Icon(Icons.mail_outline_rounded, color: muted, size: 19),
            onPressed: _useEmailSignIn,
          ),
        ] else if (!_passwordStep) ...[
          field(
            controller: _emailController,
            focusNode: _emailFocus,
            hint: 'Correo electrónico',
            icon: Icons.mail_outline_rounded,
            keyboardType: TextInputType.emailAddress,
            action: TextInputAction.continueAction,
            onSubmitted: (_) => _continueWithEmail(),
          ),
        ] else ...[
          field(
            controller: _passwordController,
            focusNode: _passwordFocus,
            hint: 'Contraseña',
            icon: Icons.lock_outline_rounded,
            obscure: !_showPassword,
            action: TextInputAction.done,
            onSubmitted: (_) => _signInWithPassword(),
            suffix: IconButton(
              tooltip: _showPassword ? 'Ocultar contraseña' : 'Mostrar contraseña',
              onPressed: () => setState(() => _showPassword = !_showPassword),
              icon: Icon(
                _showPassword ? Icons.visibility_off_outlined : Icons.visibility_outlined,
                color: muted,
                size: 18,
              ),
            ),
          ),
        ],
        if (_errorText != null) ...[
          const SizedBox(height: 12),
          Text(
            _errorText!,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Color(0xFFFF7777), fontSize: 12, height: 1.4),
          ),
        ],
        if (_successText != null) ...[
          const SizedBox(height: 12),
          Text(
            _successText!,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Color(0xFF69D69A), fontSize: 12, height: 1.4),
          ),
        ],
        if (_showEmailForm) ...[
          const SizedBox(height: 13),
          SizedBox(
            height: 46,
            child: FilledButton(
              onPressed: _isLoading
                  ? null
                  : (_passwordStep ? _signInWithPassword : _continueWithEmail),
              style: FilledButton.styleFrom(
                backgroundColor: accent,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
              ),
              child: _isLoading
                  ? const SizedBox(
                      width: 19,
                      height: 19,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    )
                  : const Text('Continuar', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
            ),
          ),
          if (_passwordStep) ...[
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: _isLoading ? null : _useAnotherEmail,
                style: TextButton.styleFrom(foregroundColor: muted),
                child: const Text('Usar otro correo'),
              ),
            ),
            TextButton(
              onPressed: _isLoading || _isSendingReset ? null : _sendPasswordReset,
              style: TextButton.styleFrom(foregroundColor: muted),
              child: Text(_isSendingReset ? 'Enviando enlace…' : '¿Olvidaste tu contraseña?'),
            ),
          ] else
            TextButton(
              onPressed: _isLoading ? null : _backToSignInOptions,
              style: TextButton.styleFrom(foregroundColor: muted),
              child: const Text('Otras opciones de inicio de sesión'),
            ),
        ],
        const SizedBox(height: 26),
        Wrap(
          alignment: WrapAlignment.center,
          children: [
            const Text('¿No tienes una cuenta? ', style: TextStyle(color: muted, fontSize: 12)),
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
                style: TextStyle(color: foreground, fontSize: 12, fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
        const SizedBox(height: 21),
        const Text(
          'Al continuar, aceptas los Términos de uso y la Política de privacidad de Numination.',
          textAlign: TextAlign.center,
          style: TextStyle(color: Color(0xFF778293), fontSize: 10, height: 1.5),
        ),
      ],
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
