import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/api.dart';
import '../../core/error_messages.dart';
import '../../core/auth_controller.dart';

import 'home_screen.dart';
import '../widgets/numi_loading_animation.dart';

const _ageConfirmedKey = 'age_14_plus';
const _bannedUnderageKey = 'banned_underage';

bool isAgeConfirmed(User? user) {
  return user?.userMetadata?[_ageConfirmedKey] == true;
}

bool isBannedUnderage(User? user) {
  return user?.userMetadata?[_bannedUnderageKey] == true;
}

Widget nextScreenAfterAuth(User? user) {
  if (user == null || !isAgeConfirmed(user) || isBannedUnderage(user)) {
    return const ConfirmAgeScreen();
  }
  return const HomeScreen();
}

class ConfirmAgeScreen extends ConsumerStatefulWidget {
  const ConfirmAgeScreen({super.key});

  @override
  ConsumerState<ConfirmAgeScreen> createState() => _ConfirmAgeScreenState();
}

class _ConfirmAgeScreenState extends ConsumerState<ConfirmAgeScreen> {
  bool _confirmed = false;
  bool _isLoading = false;
  bool _banned = false;
  String? _errorText;


  @override
  void initState() {
    super.initState();
    final authState = ref.read(authControllerProvider);
    _banned =
        isBannedUnderage(Supabase.instance.client.auth.currentUser) ||
        (authState is AuthAuthenticated && authState.bannedUnderage);
  }

  Future<void> _onContinue() async {
    if (!_confirmed || _isLoading) return;

    setState(() {
      _isLoading = true;
      _errorText = null;
    });

    try {
      final session = Supabase.instance.client.auth.currentSession;
      if (session == null) {
        throw const ApiException(
          401,
          'Tu sesión expiró. Inicia sesión nuevamente.',
        );
      }
      ApiClient.setToken(session.accessToken);

      final response = await ApiClient.post('/auth/age', {
        'confirmed14Plus': true,
      });
      final data = ApiClient.decode(response);
      if (data is! Map<String, dynamic> || data['verified'] != true) {
        throw const ApiException(500, 'El backend no confirmó la edad.');
      }

      final currentUser = Supabase.instance.client.auth.currentUser;

      if (currentUser != null) {
        final metadata = <String, dynamic>{
          ...(currentUser.userMetadata ?? const <String, dynamic>{}),
          'age_14_plus': true,
          'banned_underage': false,
          'numination_email_pending': false,
        };

        await Supabase.instance.client.auth.updateUser(
          UserAttributes(data: metadata),
        );
      }

      await ref.read(authControllerProvider.notifier).refresh();
      if (!mounted) return;

      Navigator.of(context, rootNavigator: true).pushAndRemoveUntil(
        MaterialPageRoute<void>(builder: (_) => const HomeScreen()),
        (route) => false,
      );
    } on ApiException catch (e) {
      if (mounted) setState(() => _errorText = e.message);
    } on AuthException catch (e) {
      if (mounted) {
        setState(
          () => _errorText = AppErrorMessages.fromAuthError(
            e.message,
            fallback: AppErrorMessages.ageConfirmationFailed,
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        setState(() => _errorText = AppErrorMessages.ageConfirmationFailed);
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _onUnderage() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF191919),
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: const BorderSide(color: Color(0xFF303030)),
        ),
        title: const Text(
          'Esta cuenta se bloqueará',
          style: TextStyle(
            fontWeight: FontWeight.w700,
            fontSize: 18,
            color: Color(0xFFF3F0EB),
          ),
        ),
        content: const Text(
          'Numination es solo para mayores de 14 años. Si continúas, esta cuenta quedará bloqueada y no podrás entrar.',
          style: TextStyle(
            fontSize: 14,
            height: 1.45,
            color: Color(0xFFAAA6A1),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text(
              'Cancelar',
              style: TextStyle(color: Color(0xFFAAA6A1)),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text(
              'Bloquear cuenta',
              style: TextStyle(
                color: Color(0xFFFF8989),
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
    if (ok != true || _isLoading) return;

    setState(() {
      _isLoading = true;
      _errorText = null;
    });
    try {
      final session = Supabase.instance.client.auth.currentSession;
      if (session != null) {
        ApiClient.setToken(session.accessToken);
        try {
          await ApiClient.post('/auth/age', {'confirmedUnder14': true});
        } catch (_) {}
      }
    } finally {
      await _signOut();
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _signOut() async {
    try {
      await ref.read(authControllerProvider.notifier).signOut();
    } catch (_) {
      if (mounted) {
        setState(
          () => _errorText = 'No se pudo cerrar la sesión. Inténtalo de nuevo.',
        );
      }
    }
  }

  Widget _buildBrand() {
    return RichText(
      text: const TextSpan(
        style: TextStyle(
          fontSize: 29,
          height: 1,
          fontWeight: FontWeight.w700,
          letterSpacing: -1.1,
        ),
        children: [
          TextSpan(
            text: 'Numi',
            style: TextStyle(color: Color(0xFFF3F3F3)),
          ),
          TextSpan(
            text: 'nation',
            style: TextStyle(color: Color(0xFF8957E5)),
          ),
        ],
      ),
    );
  }

  Future<void> _openLegalUrl(String url) async {
    try {
      final opened = await launchUrl(
        Uri.parse(url),
        mode: LaunchMode.externalApplication,
      );
      if (!opened && mounted) {
        setState(() => _errorText = 'No se pudo abrir el documento.');
      }
    } catch (_) {
      if (mounted) {
        setState(() => _errorText = 'No se pudo abrir el documento.');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _signOut();
      },
      child: Scaffold(
        backgroundColor: const Color(0xFF10100F),
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              return Stack(
                children: [
                  Positioned(
                    top: 25,
                    left: 25,
                    child: _buildBrand(),
                  ),
                  Positioned.fill(
                    child: LayoutBuilder(
                      builder: (context, bodyConstraints) {
                        final titleSize = (bodyConstraints.maxWidth * 0.075)
                            .clamp(36.0, 54.0)
                            .toDouble();

                        return SingleChildScrollView(
                          padding: const EdgeInsets.fromLTRB(24, 88, 24, 30),
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              minHeight: (bodyConstraints.maxHeight - 118)
                                  .clamp(0.0, double.infinity)
                                  .toDouble(),
                            ),
                            child: Center(
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  maxWidth: 500,
                                ),
                                child: _banned
                                    ? _bannedBody()
                                    : _confirmBody(titleSize: titleSize),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _confirmBody({required double titleSize}) {
    final canContinue = _confirmed && !_isLoading;

    return Column(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text(
          'Antes de empezar',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: const Color(0xFFF3F0EB),
            fontFamily: 'serif',
            fontSize: titleSize,
            height: 1.08,
            fontWeight: FontWeight.w400,
            letterSpacing: -1.1,
          ),
        ),
        const SizedBox(height: 14),
        const Text(
          'Confirma este requisito para continuar a tu cuenta',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: Color(0xFF999693),
            fontSize: 15,
            height: 1.45,
          ),
        ),
        const SizedBox(height: 38),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(23, 23, 23, 22),
          decoration: BoxDecoration(
            color: const Color(0xFF191919),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: const Color(0xFF303030)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.2),
                blurRadius: 26,
                offset: const Offset(0, 12),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: _isLoading
                      ? null
                      : () => setState(() => _confirmed = !_confirmed),
                  borderRadius: BorderRadius.circular(10),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: 3,
                      horizontal: 1,
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 170),
                          curve: Curves.easeOutCubic,
                          width: 21,
                          height: 21,
                          margin: const EdgeInsets.only(top: 1),
                          decoration: BoxDecoration(
                            color: _confirmed
                                ? const Color(0xFFF3F0E9)
                                : const Color(0xFF202020),
                            borderRadius: BorderRadius.circular(5),
                            border: Border.all(
                              color: _confirmed
                                  ? const Color(0xFFF3F0E9)
                                  : const Color(0xFF555555),
                              width: 1.2,
                            ),
                          ),
                          child: _confirmed
                              ? const Icon(
                                  Icons.check_rounded,
                                  size: 16,
                                  color: Color(0xFF171717),
                                )
                              : null,
                        ),
                        const SizedBox(width: 13),
                        Expanded(
                          child: Wrap(
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              const Text(
                                'Confirmo que tengo 14 años o más y acepto las ',
                                style: TextStyle(
                                  color: Color(0xFFAAA6A1),
                                  fontSize: 14,
                                  height: 1.55,
                                ),
                              ),
                              GestureDetector(
                                onTap: () => _openLegalUrl(
                                  'https://numination-swart.vercel.app/terminos',
                                ),
                                child: const Text(
                                  'condiciones de uso',
                                  style: TextStyle(
                                    color: Color(0xFF8EB4E8),
                                    fontSize: 14,
                                    height: 1.55,
                                    decoration: TextDecoration.underline,
                                  ),
                                ),
                              ),
                              const Text(
                                ' y la ',
                                style: TextStyle(
                                  color: Color(0xFFAAA6A1),
                                  fontSize: 14,
                                  height: 1.55,
                                ),
                              ),
                              GestureDetector(
                                onTap: () => _openLegalUrl(
                                  'https://numination-swart.vercel.app/privacidad',
                                ),
                                child: const Text(
                                  'política de privacidad',
                                  style: TextStyle(
                                    color: Color(0xFF8EB4E8),
                                    fontSize: 14,
                                    height: 1.55,
                                    decoration: TextDecoration.underline,
                                  ),
                                ),
                              ),
                              const Text(
                                ' de Numination.',
                                style: TextStyle(
                                  color: Color(0xFFAAA6A1),
                                  fontSize: 14,
                                  height: 1.55,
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
              if (_errorText != null) ...[
                const SizedBox(height: 13),
                Text(
                  _errorText!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Color(0xFFFF8989),
                    fontSize: 13,
                    height: 1.35,
                  ),
                ),
              ],
              const SizedBox(height: 23),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton(
                  onPressed: canContinue ? _onContinue : null,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFF3F0E9),
                    foregroundColor: const Color(0xFF171717),
                    disabledBackgroundColor: const Color(0xFF525252),
                    disabledForegroundColor: const Color(0xFFB8B8B8),
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  child: _isLoading
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: NumiLoadingAnimation(),
                        )
                      : const Text(
                          'Confirmar y continuar',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                ),
              ),
              const SizedBox(height: 17),
              Center(
                child: GestureDetector(
                  onTap: _isLoading ? null : _onUnderage,
                  child: const Text(
                    'Tengo menos de 14 años',
                    style: TextStyle(
                      color: Color(0xFF92908D),
                      fontSize: 13,
                      decoration: TextDecoration.underline,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _bannedBody() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(25, 28, 25, 25),
      decoration: BoxDecoration(
        color: const Color(0xFF191919),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFF303030)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'Cuenta bloqueada',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Color(0xFFF3F0EB),
              fontFamily: 'serif',
              fontSize: 36,
              fontWeight: FontWeight.w400,
            ),
          ),
          const SizedBox(height: 14),
          const Text(
            'Esta cuenta está bloqueada porque se declaró que su titular es menor de 14 años. Numination no está disponible para esta cuenta.',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Color(0xFF999693),
              fontSize: 14,
              height: 1.5,
            ),
          ),
          const SizedBox(height: 25),
          SizedBox(
            width: double.infinity,
            height: 48,
            child: ElevatedButton(
              onPressed: _signOut,
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFF3F0E9),
                foregroundColor: const Color(0xFF171717),
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              child: const Text(
                'Salir',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
              ),
            ),
          ),
        ],
      ),
    );
  }

}
