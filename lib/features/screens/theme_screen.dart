import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:numination/core/l10n_extensions.dart';
import 'package:numination/core/theme.dart';
import 'package:numination/core/theme_controller.dart';

class ThemeScreen extends ConsumerWidget {
  const ThemeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mode = ref.watch(themeControllerProvider);
    final palette = ref.watch(appPaletteProvider);

    return Scaffold(
      backgroundColor: palette.background,
      appBar: AppBar(
        title: Text(context.l10n.changeTheme),
        backgroundColor: palette.background,
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          for (final m in AppThemeMode.values)
            ListTile(
              title: Text(m.label),
              trailing: mode == m
                  ? Icon(Icons.check, color: palette.accent)
                  : null,
              onTap: () =>
                  ref.read(themeControllerProvider.notifier).setMode(m),
            ),
        ],
      ),
    );
  }
}
