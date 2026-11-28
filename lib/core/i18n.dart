import 'package:flutter/widgets.dart';

import '../l10n/gen/app_localizations.dart';

class AppLocale {
  static BuildContext? _context;

  static const Map<String, Map<String, String>> _extraTranslations = {
    'en': {
      'project_name_required': 'Enter a name for your project.',
      'folder_dialog_title': 'Choose the project folder',
      'folder_open_error': 'Could not open the selected folder:',
      'local_folder_required': 'Choose a local folder first.',
      'local_import_partial':
          'The project was created, but some files could not be imported. Check your connection and import them again. Details:',
      'import_summary':
          'Imported {imported} files. Skipped {skipped} binary, sensitive, or oversized files.',
      'back': 'Back',
      'previous_step': 'Previous step',
      'coder_new_project': 'Coder · New project',
      'workspace_eyebrow': 'CODER WORKSPACE',
      'workspace_title': 'Your space to build',
      'workspace_subtitle': 'Project, files, and changes in one place.',
      'step_name': 'Name',
      'step_type': 'Type',
      'project_name_title': 'Project name',
      'project_name_description':
          'Choose a name, then select where Coder should work.',
      'project_name_label': 'Name',
      'project_name_hint': 'My project',
      'project_type_title': 'Project type',
      'project_type_description': 'Choose where you want Coder to work.',
      'cloud_project': 'In the cloud',
      'cloud_project_description':
          'Start a cloud project from scratch and open its Coder chat.',
      'local_project': 'Local folder',
      'local_project_description':
          'Choose a folder that Numination can read and update.',
      'choose_local_folder': 'Choose local folder',
      'change_folder': 'Change folder',
      'local_folder_warning':
          'Coder can create, edit, and delete files inside this folder. Back up important files before continuing.',
      'local_sync_description':
          'Supported text files are copied into the workspace. Files Coder creates, updates, or deletes are synchronized back to this folder.',
      'create_project': 'Create project',
      'next': 'Next',
      'creating_project': 'Creating project…',
      'importing_files': 'Importing {count} files…',
      'wizard_footer':
          'Coder works with the files in its project workspace. You can manage them from the file panel.',
      'chat_one': '{count} chat',
      'chat_many': '{count} chats',
      'open_in_coder': 'Open in Coder',
      'project_no_chats': 'This project does not have any chats yet.',
      'memory_subtitle': 'What Numination remembers from your chats',
      'email_preferences': 'Numination emails',
      'email_preferences_subtitle':
          'Security alerts, product updates, and newsletter',
      'terms_of_use': 'Terms of use',
      'terms_subtitle': 'Conditions for using Numination',
      'privacy_web_policy': 'Website privacy policy',
      'privacy_web_subtitle': 'How we handle your data',
      'automatic_updates': 'Automatic updates',
      'automatic_updates_subtitle':
          'Automatically check for and download new Numination versions',
      'credits': 'Credits',
      'credits_subtitle': 'Check your balance and get more credits',
      'subscriptions': 'Subscriptions',
      'subscriptions_subtitle': 'Plans, weekly credits, and benefits',
      'refresh_plans': 'Refresh plans',
      'choose_plan': 'Choose your plan',
      'plans_intro':
          'More credits for your conversations, projects, and AI tools.',
      'plans_load_failed':
          'We could not load the plans. Check your connection and try again.',
      'back_to_chats': 'Back to your chats',
      'menu': 'Menu',
      'undo_changes': 'Undo changes',
      'hide_files': 'Hide files',
      'show_files': 'Show files',
      'download_project_zip': 'Download project ZIP',
      'project_files': 'PROJECT FILES',
      'project_no_files': 'This project does not have any files yet.',
      'coder_prompt': 'Describe what you want to build…',
      'stop_dictation': 'Stop dictation',
      'dictate_message': 'Dictate message',
      'stop': 'Stop',
      'send': 'Send',
      'local_sync_success':
          'Changes synced to the local folder: {written} file(s) updated, {deleted} deleted.',
      'local_sync_error':
          'Coder updated the workspace, but the local folder could not be synchronized:',
      'zip_saved': 'ZIP saved:',
    },
    'es': {
      'project_name_required': 'Escribe un nombre para el proyecto.',
      'folder_dialog_title': 'Selecciona la carpeta del proyecto',
      'folder_open_error': 'No se pudo abrir la carpeta seleccionada:',
      'local_folder_required': 'Selecciona primero una carpeta local.',
      'local_import_partial':
          'El proyecto se creó, pero la importación quedó incompleta. Revisa tu conexión e importa de nuevo los archivos necesarios. Detalle:',
      'import_summary':
          'Se importaron {imported} archivos. Se omitieron {skipped} archivos binarios, sensibles o demasiado grandes.',
      'back': 'Volver',
      'previous_step': 'Paso anterior',
      'coder_new_project': 'Coder · Nuevo proyecto',
      'workspace_eyebrow': 'ESPACIO DE TRABAJO CODER',
      'workspace_title': 'Tu espacio para construir',
      'workspace_subtitle': 'Proyecto, archivos y cambios en un solo lugar.',
      'step_name': 'Nombre',
      'step_type': 'Tipo',
      'project_name_title': 'Nombre del proyecto',
      'project_name_description':
          'Elige un nombre y después selecciona dónde trabajará Coder.',
      'project_name_label': 'Nombre',
      'project_name_hint': 'Mi proyecto',
      'project_type_title': 'Tipo de proyecto',
      'project_type_description': 'Selecciona dónde quieres que trabaje Coder.',
      'cloud_project': 'En la nube',
      'cloud_project_description':
          'Crea un proyecto en la nube desde cero y abre su chat de Coder.',
      'local_project': 'Carpeta local',
      'local_project_description':
          'Selecciona una carpeta que Numination pueda leer y actualizar.',
      'choose_local_folder': 'Elegir carpeta local',
      'change_folder': 'Cambiar carpeta',
      'local_folder_warning':
          'Coder puede crear, editar y eliminar archivos dentro de esta carpeta. Haz una copia de seguridad de lo importante antes de continuar.',
      'local_sync_description':
          'Los archivos de texto compatibles se copian al espacio de trabajo. Los archivos que Coder cree, actualice o elimine se sincronizarán con esta carpeta.',
      'create_project': 'Crear proyecto',
      'next': 'Siguiente',
      'creating_project': 'Creando proyecto…',
      'importing_files': 'Importando {count} archivos…',
      'wizard_footer':
          'Coder trabaja con los archivos de su espacio de proyecto. Puedes administrarlos desde el panel de archivos.',
      'chat_one': '{count} chat',
      'chat_many': '{count} chats',
      'open_in_coder': 'Abrir en Coder',
      'project_no_chats': 'Este proyecto todavía no tiene chats.',
      'memory_subtitle': 'Lo que Numination recuerda de tus chats',
      'email_preferences': 'Correos de Numination',
      'email_preferences_subtitle':
          'Alertas de seguridad, novedades y newsletter',
      'terms_of_use': 'Términos de uso',
      'terms_subtitle': 'Condiciones para usar Numination',
      'privacy_web_policy': 'Política de privacidad web',
      'privacy_web_subtitle': 'Cómo tratamos tus datos',
      'automatic_updates': 'Actualizaciones automáticas',
      'automatic_updates_subtitle':
          'Detecta y descarga nuevas versiones de Numination automáticamente',
      'credits': 'Créditos',
      'credits_subtitle': 'Consulta tu saldo y consigue más créditos',
      'subscriptions': 'Suscripciones',
      'subscriptions_subtitle': 'Planes, créditos semanales y beneficios',
      'refresh_plans': 'Actualizar planes',
      'choose_plan': 'Elige tu plan',
      'plans_intro':
          'Más créditos para tus conversaciones, proyectos y herramientas de IA.',
      'plans_load_failed':
          'No pudimos cargar los planes. Comprueba tu conexión e inténtalo de nuevo.',
      'back_to_chats': 'Volver a tus chats',
      'menu': 'Menú',
      'undo_changes': 'Deshacer cambios',
      'hide_files': 'Ocultar archivos',
      'show_files': 'Mostrar archivos',
      'download_project_zip': 'Descargar proyecto ZIP',
      'project_files': 'ARCHIVOS DEL PROYECTO',
      'project_no_files': 'Este proyecto aún no tiene archivos.',
      'coder_prompt': 'Describe qué quieres construir…',
      'stop_dictation': 'Detener dictado',
      'dictate_message': 'Dictar mensaje',
      'stop': 'Detener',
      'send': 'Enviar',
      'local_sync_success':
          'Cambios integrados en la carpeta local: {written} archivo(s) actualizado(s), {deleted} eliminado(s).',
      'local_sync_error':
          'Coder actualizó el espacio de trabajo, pero no se pudo sincronizar la carpeta local:',
      'zip_saved': 'ZIP guardado:',
    },
  };

  static void bind(BuildContext context) {
    _context = context;
  }

  static String of(String key, {Map<String, String>? params}) {
    final context = _context;
    if (context != null) {
      final l10n = AppLocalizations.of(context);
      if (l10n != null) {
        // Prefer generated localizations when available.
        try {
          final value = _lookupGenerated(l10n, key);
          if (value != null) {
            return _applyParams(value, params);
          }
        } catch (_) {}
      }
    }

    final lang = Localizations.localeOf(context ?? WidgetsBinding.instance.rootElement!).languageCode;
    final map = _extraTranslations[lang] ?? _extraTranslations['es']!;
    final value = map[key] ?? key;
    return _applyParams(value, params);
  }

  static String _applyParams(String value, Map<String, String>? params) {
    if (params == null || params.isEmpty) return value;
    var result = value;
    params.forEach((k, v) {
      result = result.replaceAll('{$k}', v);
    });
    return result;
  }

  static String? _lookupGenerated(AppLocalizations l10n, String key) {
    // Fallback map for keys that may not be in generated class yet.
    return null;
  }
}
