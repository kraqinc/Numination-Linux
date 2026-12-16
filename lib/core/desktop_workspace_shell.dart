import 'package:flutter/material.dart';
import 'package:lucide_flutter/lucide_flutter.dart';

import '../features/screens/coder_screen.dart';
import '../features/screens/projects_screen.dart';
import '../features/screens/shared_chats.dart';
import '../features/screens/connectors_screen.dart';
import '../features/screens/memory_screen.dart';
import '../features/screens/credits_hub_screen.dart';
import '../features/screens/notification_screen.dart';
import '../features/screens/settings_screen.dart';

/// Navegación de primer nivel exclusiva para las aplicaciones de escritorio.
/// El navegador y las pantallas existentes siguen siendo los responsables de
/// sus flujos y del estado; esta barra solo organiza el espacio de trabajo.
class DesktopWorkspaceShell extends StatefulWidget {
  const DesktopWorkspaceShell({
    super.key,
    required this.child,
    required this.navigatorKey,
  });

  final Widget child;
  final GlobalKey<NavigatorState> navigatorKey;

  @override
  State<DesktopWorkspaceShell> createState() => _DesktopWorkspaceShellState();
}

class _DesktopWorkspaceShellState extends State<DesktopWorkspaceShell> {
  int _selected = 0;

  void _open(Widget page, int index) {
    final navigator = widget.navigatorKey.currentState;
    if (navigator == null) return;
    setState(() => _selected = index);
    navigator.push(MaterialPageRoute<void>(builder: (_) => page));
  }

  void _openChat() {
    final navigator = widget.navigatorKey.currentState;
    if (navigator == null) return;
    setState(() => _selected = 0);
    navigator.popUntil((route) => route.isFirst);
  }

  @override
  Widget build(BuildContext context) {
    // Usa la paleta que ya está aplicada al Navigator. No impone un tema
    // distinto al usuario ni afecta los tamaños de las pantallas móviles.
    final scheme = Theme.of(context).colorScheme;
    final line = scheme.outlineVariant;
    final foreground = scheme.onSurface;

    Widget item({
      required int index,
      required IconData icon,
      required String label,
      required VoidCallback onTap,
    }) {
      final selected = _selected == index;
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Tooltip(
          message: label,
          waitDuration: const Duration(milliseconds: 450),
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: Material(
              color: Colors.transparent,
              borderRadius: BorderRadius.circular(12),
              child: InkWell(
                onTap: onTap,
                borderRadius: BorderRadius.circular(12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 160),
                      width: 44,
                      height: 40,
                      decoration: BoxDecoration(
                        color: selected
                            ? scheme.primary.withValues(alpha: 0.13)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: selected
                              ? scheme.primary.withValues(alpha: 0.23)
                              : Colors.transparent,
                        ),
                      ),
                      child: Icon(
                        icon,
                        size: 19,
                        color: selected
                            ? scheme.primary
                            : foreground.withValues(alpha: 0.68),
                      ),
                    ),
                    const SizedBox(height: 3),
                    SizedBox(
                      width: 66,
                      height: 13,
                      child: Text(
                        label,
                        maxLines: 1,
                        textAlign: TextAlign.center,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: selected
                              ? scheme.primary
                              : foreground.withValues(alpha: 0.62),
                          fontSize: 8.5,
                          fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                          letterSpacing: -0.1,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    Widget separator() => Padding(
      padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 16),
      child: Container(height: 1, color: line.withValues(alpha: 0.8)),
    );

    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      body: Row(
        children: [
          Material(
            color: Theme.of(context).colorScheme.surface,
            child: Container(
              width: 72,
              decoration: BoxDecoration(
                border: Border(right: BorderSide(color: line)),
              ),
              child: SafeArea(
                child: Column(
                  children: [
                    const SizedBox(height: 12),
                    Tooltip(
                      message: 'Numination',
                      child: SizedBox(
                        width: 42,
                        height: 42,
                        child: Center(
                          child: Image.asset(
                            'assets/images/logo/logo_n.png',
                            width: 30,
                            height: 30,
                            fit: BoxFit.contain,
                            errorBuilder: (_, _, _) => Icon(
                              LucideIcons.sparkles,
                              color: scheme.primary,
                              size: 23,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 19),
                    item(
                      index: 0,
                      icon: LucideIcons.messageSquare,
                      label: 'Chat',
                      onTap: _openChat,
                    ),
                    item(
                      index: 1,
                      icon: LucideIcons.code2,
                      label: 'Coder',
                      onTap: () => _open(
                        const CoderScreen(createNew: true),
                        1,
                      ),
                    ),
                    item(
                      index: 2,
                      icon: LucideIcons.folder,
                      label: 'Proyectos',
                      onTap: () => _open(const ProjectsScreen(), 2),
                    ),
                    separator(),
                    item(
                      index: 3,
                      icon: LucideIcons.messagesSquare,
                      label: 'Chats compartidos',
                      onTap: () => _open(const SharedChatsScreen(), 3),
                    ),
                    item(
                      index: 4,
                      icon: LucideIcons.plug,
                      label: 'Conectores',
                      onTap: () => _open(const ConnectorsScreen(), 4),
                    ),
                    item(
                      index: 5,
                      icon: LucideIcons.brain,
                      label: 'Memoria',
                      onTap: () => _open(const MemoryScreen(), 5),
                    ),
                    item(
                      index: 6,
                      icon: LucideIcons.wallet,
                      label: 'Créditos y planes',
                      onTap: () => _open(const CreditsHubScreen(), 6),
                    ),
                    const Spacer(),
                    item(
                      index: 7,
                      icon: LucideIcons.bell,
                      label: 'Notificaciones',
                      onTap: () => _open(const NotificationScreen(), 7),
                    ),
                    item(
                      index: 8,
                      icon: LucideIcons.settings2,
                      label: 'Ajustes',
                      onTap: () => _open(const SettingsScreen(), 8),
                    ),
                    const SizedBox(height: 12),
                  ],
                ),
              ),
            ),
          ),
          Expanded(child: widget.child),
        ],
      ),
    );
  }
}
