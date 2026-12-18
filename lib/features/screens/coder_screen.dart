import 'dart:convert';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_flutter/lucide_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/api.dart';
import '../../core/i18n.dart';
import '../../core/local_project_sync.dart';
import '../../core/models.dart';
import '../../core/theme.dart';
import '../../core/theme_controller.dart';
import 'coder_chat_screen.dart';

class CoderScreen extends ConsumerStatefulWidget {
  const CoderScreen({super.key, this.createNew = false, this.initialPrompt, this.modal = false});

  final bool createNew;
  final String? initialPrompt;
  final bool modal;

  @override
  ConsumerState<CoderScreen> createState() => _CoderScreenState();
}

class _CoderScreenState extends ConsumerState<CoderScreen> {
  final _nameController = TextEditingController();
  final _descriptionController = TextEditingController();
  final _instructionsController = TextEditingController();
  final List<PlatformFile> _knowledgeFiles = <PlatformFile>[];

  static const _allowedKnowledgeExtensions = <String>{
    'txt', 'md', 'markdown', 'csv', 'json', 'yaml', 'yml', 'toml',
    'dart', 'py', 'js', 'jsx', 'ts', 'tsx', 'html', 'css', 'scss',
    'xml', 'sql', 'sh', 'kt', 'java', 'go', 'rs', 'swift', 'env',
    'gradle', 'properties', 'c', 'h', 'cpp', 'php',
  };
  String? _localDirectoryPath;
  bool _isCreating = false;
  int _importProgress = 0;
  String? _errorText;
  bool _openingRecentProject = true;
  bool _isPickingKnowledgeFiles = false;

  @override
  void initState() {
    super.initState();
    if (widget.createNew) {
      _openingRecentProject = false;
    } else {
      _openRecentProject();
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _descriptionController.dispose();
    _instructionsController.dispose();
    super.dispose();
  }


  Future<void> _openRecentProject() async {
    try {
      final response = await ApiClient.get('/projects');
      final data = ApiClient.decode(response) as Map<String, dynamic>;
      final projects =
          (data['projects'] as List? ?? [])
              .whereType<Map>()
              .map((row) => Project.fromJson(Map<String, dynamic>.from(row)))
              .toList()
            ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

      if (!mounted) return;
      if (projects.isEmpty) {
        setState(() => _openingRecentProject = false);
        return;
      }

      final project = projects.first;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(
          builder: (_) =>
              CoderChatScreen(projectId: project.id, projectName: project.name),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      setState(() => _openingRecentProject = false);
    }
  }

  Future<void> _pickKnowledgeFiles() async {
    if (_isPickingKnowledgeFiles || _isCreating) return;
    setState(() => _isPickingKnowledgeFiles = true);
    try {
      final result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: _allowedKnowledgeExtensions.toList(),
      );
      if (!mounted || result.isEmpty) return;
      final merged = <String, PlatformFile>{
        for (final file in _knowledgeFiles) file.name: file,
      };
      final rejected = <String>[];
      for (final file in result) {
        final extension = (file.extension ?? '').toLowerCase();
        if (!_allowedKnowledgeExtensions.contains(extension)) {
          rejected.add(file.name);
          continue;
        }
        final fileLength = await file.length();
        if (fileLength > 1024 * 1024) {
          rejected.add(file.name + ' (supera 1 MB)');
          continue;
        }
        merged[file.name] = file;
      }
      if (merged.length > 8) {
        rejected.add('Límite máximo: 8 archivos por proyecto');
      }
      setState(() {
        _knowledgeFiles
          ..clear()
          ..addAll(merged.values.take(8));
        _errorText = rejected.isEmpty
            ? null
            : 'No se añadieron algunos archivos. Se admiten archivos de texto y código de hasta 1 MB. ' + rejected.join(', ');
      });
    } catch (error) {
      if (mounted) {
        setState(() => _errorText = 'No se pudieron seleccionar los archivos: ' + error.toString());
      }
    } finally {
      if (mounted) setState(() => _isPickingKnowledgeFiles = false);
    }
  }

  void _removeKnowledgeFile(PlatformFile file) {
    setState(() {
      _knowledgeFiles.removeWhere((item) => item.name == file.name);
      _errorText = null;
    });
  }

  Future<String> _readKnowledgeFile(PlatformFile file) async {
    final bytes = await file.readAsBytes();
    return utf8.decode(bytes, allowMalformed: false);
  }

  Future<void> _chooseLocalFolder() async {
    try {
      final path = await FilePicker.getDirectoryPath(
        dialogTitle: AppLocale.t('folder_dialog_title'),
      );
      if (!mounted || path == null || path.trim().isEmpty) return;
      setState(() {
        _localDirectoryPath = path;
        _errorText = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _errorText = '${AppLocale.t('folder_open_error')} $error';
      });
    }
  }

  Future<void> _createProject() async {
    final name = _nameController.text.trim();
    final description = _descriptionController.text.trim();
    final instructions = _instructionsController.text.trim();
    if (name.isEmpty || _isCreating) {
      if (name.isEmpty) {
        setState(() => _errorText = 'Escribe un nombre para el proyecto.');
      }
      return;
    }
    if (description.length > 500) {
      setState(() => _errorText = 'La descripción no puede superar 500 caracteres.');
      return;
    }

    setState(() {
      _isCreating = true;
      _importProgress = 0;
      _errorText = null;
    });

    final partialErrors = <String>[];
    LocalProjectImportResult? localImportResult;
    String projectId = '';
    var projectName = name;

    try {
      final response = await ApiClient.post('/projects', {
        'name': name,
        'description': description,
      });
      final data = ApiClient.decode(response) as Map<String, dynamic>;
      final project = Map<String, dynamic>.from(data['project'] as Map);
      projectId = project['id']?.toString() ?? '';
      projectName = project['name']?.toString() ?? name;
      if (projectId.isEmpty) {
        throw Exception('El servidor no devolvió el identificador del proyecto.');
      }

      final referenceNames = _knowledgeFiles.map((file) => file.name).toList();
      final notes = StringBuffer()
        ..writeln('# ' + projectName)
        ..writeln()
        ..writeln('## Descripción del proyecto')
        ..writeln(description.isEmpty ? 'Sin descripción todavía.' : description)
        ..writeln()
        ..writeln('## Instrucciones del proyecto')
        ..writeln(
          instructions.isEmpty
              ? 'No hay instrucciones adicionales. Sigue las indicaciones de cada conversación.'
              : instructions,
        )
        ..writeln()
        ..writeln('## Archivos de referencia')
        ..writeln(
          referenceNames.isEmpty
              ? 'Todavía no se han adjuntado archivos de referencia.'
              : referenceNames.map((file) => '- ' + file).join('\n'),
        )
        ..writeln()
        ..writeln('## Preferencias')
        ..writeln('- Conserva las decisiones y convenciones indicadas en estas instrucciones.')
        ..writeln('- Antes de reemplazar archivos, explica los cambios y conserva el trabajo existente.');

      try {
        final filesResponse = await ApiClient.get(
          '/projects/' + Uri.encodeComponent(projectId) + '/files',
        );
        final filesData =
            ApiClient.decode(filesResponse) as Map<String, dynamic>;
        final files = (filesData['files'] as List? ?? [])
            .whereType<Map>()
            .map((row) => Map<String, dynamic>.from(row))
            .toList();
        Map<String, dynamic>? starter;
        for (final file in files) {
          if (file['path']?.toString() == 'NUMINATION.md') {
            starter = file;
            break;
          }
        }

        if (starter != null && starter['id'] != null) {
          await ApiClient.put(
            '/projects/' + Uri.encodeComponent(projectId) + '/files/' +
                Uri.encodeComponent(starter['id'].toString()),
            {'content': notes.toString()},
          );
        } else {
          await ApiClient.post(
            '/projects/' + Uri.encodeComponent(projectId) + '/files',
            {
              'name': 'NUMINATION.md',
              'path': 'NUMINATION.md',
              'isDirectory': false,
              'content': notes.toString(),
            },
          );
        }
      } catch (error) {
        partialErrors.add('No se pudieron guardar las instrucciones del proyecto: ' + error.toString());
      }

      for (var index = 0; index < _knowledgeFiles.length; index++) {
        final file = _knowledgeFiles[index];
        try {
          final content = await _readKnowledgeFile(file);
          final safeName = file.name.replaceAll(
            RegExp(r'[^A-Za-z0-9._-]'),
            '_',
          );
          final referencePath = 'referencias/' +
              (index + 1).toString().padLeft(2, '0') +
              '-' +
              safeName;
          await ApiClient.post(
            '/projects/' + Uri.encodeComponent(projectId) + '/files',
            {
              'name': safeName,
              'path': referencePath,
              'isDirectory': false,
              'content': content,
            },
          );
        } catch (error) {
          partialErrors.add('No se pudo importar ' + file.name + ': ' + error.toString());
        }
        if (mounted) setState(() => _importProgress = index + 1);
      }

      final sourcePath = _localDirectoryPath;
      if (sourcePath != null) {
        try {
          localImportResult = await LocalProjectSyncService.importDirectoryToCloud(
            projectId: projectId,
            directoryPath: sourcePath,
            onProgress: (current, total) {
              if (mounted) setState(() => _importProgress = current);
            },
          );
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString(
            'numination.coder.localDirectory.' + projectId,
            sourcePath,
          );
        } catch (error) {
          partialErrors.add('La carpeta local se importó parcialmente: ' + error.toString());
        }
      }

      if (!mounted) return;
      final messenger = ScaffoldMessenger.maybeOf(context);
      Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(
          builder: (_) => CoderChatScreen(
            projectId: projectId,
            projectName: projectName,
            localDirectoryPath: sourcePath,
            initialPrompt: widget.initialPrompt,
          ),
        ),
      );

      final messages = <String>[];
      if (partialErrors.isNotEmpty) {
        messages.add(partialErrors.join('\n'));
      }
      if (localImportResult != null && localImportResult.skippedFiles > 0) {
        messages.add(
          AppLocale.t('import_summary')
              .replaceAll('{imported}', localImportResult.importedFiles.toString())
              .replaceAll('{skipped}', localImportResult.skippedFiles.toString()),
        );
      }
      if (messages.isNotEmpty) {
        messenger?.showSnackBar(
          SnackBar(
            content: Text(messages.join('\n')),
            duration: const Duration(seconds: 8),
          ),
        );
      }
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _isCreating = false;
        _errorText = error.message;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _isCreating = false;
        _errorText = 'No se pudo crear el proyecto: ' + error.toString();
      });
    }
  }


  String _folderDisplayName(String path) {
    final parts = path
        .replaceAll('\\', '/')
        .split('/')
        .where((part) => part.isNotEmpty)
        .toList();
    return parts.isEmpty ? path : parts.last;
  }

  @override
  Widget build(BuildContext context) {
    final desktop = Platform.isWindows || Platform.isLinux || Platform.isMacOS;
    final palette = desktop
        ? AppPalette.of(AppThemeMode.dark)
        : ref.watch(appPaletteProvider);

    if (_openingRecentProject) {
      return Theme(
        data: buildTheme(palette),
        child: Scaffold(
          backgroundColor: palette.background,
          body: Center(child: CircularProgressIndicator(color: palette.accent)),
        ),
      );
    }

    final dialogHeight = (MediaQuery.sizeOf(context).height - 48)
        .clamp(320.0, 700.0)
        .toDouble();
    final dialogWidth = MediaQuery.sizeOf(context).width > 680
        ? 635.0
        : MediaQuery.sizeOf(context).width - 48;

    InputDecoration fieldDecoration(String label, String hint) =>
        InputDecoration(
          labelText: label,
          hintText: hint,
          filled: true,
          fillColor: palette.surfaceAlt,
          labelStyle: TextStyle(color: palette.textSecondary),
          hintStyle: TextStyle(color: palette.textSecondary),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 14,
            vertical: 14,
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: BorderSide(color: palette.border),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: BorderSide(color: palette.border),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: BorderSide(color: palette.accent, width: 1.2),
          ),
        );

    final scaffold = Scaffold(
        backgroundColor: widget.modal && desktop ? palette.surface : palette.background,
        appBar: widget.modal && desktop ? null : AppBar(
          backgroundColor: palette.background,
          elevation: 0,
          leading: IconButton(
            tooltip: 'Volver',
            onPressed: _isCreating ? null : () => Navigator.maybePop(context),
            icon: Icon(LucideIcons.arrowLeft, color: palette.textPrimary),
          ),
          title: Text(
            'Coder · Nuevo proyecto',
            style: TextStyle(
              color: palette.textPrimary,
              fontWeight: FontWeight.w700,
              fontSize: 16,
            ),
          ),
        ),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 980),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(24, 16, 24, 28),
                children: [
                  if (widget.modal && desktop) ...[
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Crear proyecto',
                                style: TextStyle(
                                  color: palette.textPrimary,
                                  fontSize: 19,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'Organiza instrucciones, archivos y contexto para tu espacio de trabajo.',
                                style: TextStyle(
                                  color: palette.textSecondary,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: 'Cerrar',
                          onPressed: _isCreating
                              ? null
                              : () => Navigator.maybePop(context),
                          icon: const Icon(LucideIcons.x, size: 18),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                  ],
                  if (!(widget.modal && desktop)) ...[
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(
                          color: palette.accent.withValues(alpha: .12),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Icon(
                          LucideIcons.code2,
                          color: palette.accent,
                          size: 21,
                        ),
                      ),
                      const SizedBox(width: 13),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Crear proyecto',
                              style: TextStyle(
                                color: palette.textPrimary,
                                fontSize: 21,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Organiza instrucciones, archivos y contexto en un espacio de trabajo.',
                              style: TextStyle(
                                color: palette.textSecondary,
                                fontSize: 12,
                                height: 1.4,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 22),
                  ],
                  Container(
                    padding: const EdgeInsets.all(22),
                    decoration: BoxDecoration(
                      color: palette.surface,
                      border: Border.all(color: palette.border),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Nombre del proyecto',
                          style: TextStyle(
                            color: palette.textPrimary,
                            fontWeight: FontWeight.w600,
                            fontSize: 13,
                          ),
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: _nameController,
                          autofocus: desktop,
                          maxLength: 100,
                          enabled: !_isCreating,
                          textInputAction: TextInputAction.next,
                          cursorColor: palette.accent,
                          style: TextStyle(
                            color: palette.textPrimary,
                            fontSize: 14,
                          ),
                          decoration: fieldDecoration(
                            'Nombre',
                            'Ej. Rediseño web Numination',
                          ).copyWith(
                            counterStyle: TextStyle(
                              color: palette.textSecondary,
                              fontSize: 10,
                            ),
                            prefixIcon: Icon(
                              LucideIcons.folder,
                              color: palette.textSecondary,
                              size: 18,
                            ),
                          ),
                        ),
                        const SizedBox(height: 5),
                        Text(
                          'Descripción (opcional)',
                          style: TextStyle(
                            color: palette.textPrimary,
                            fontWeight: FontWeight.w600,
                            fontSize: 13,
                          ),
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: _descriptionController,
                          enabled: !_isCreating,
                          maxLength: 500,
                          maxLines: 2,
                          minLines: 1,
                          style: TextStyle(
                            color: palette.textPrimary,
                            fontSize: 13,
                          ),
                          decoration: fieldDecoration(
                            'Descripción',
                            '¿De qué trata este proyecto?',
                          ).copyWith(
                            counterStyle: TextStyle(
                              color: palette.textSecondary,
                              fontSize: 10,
                            ),
                          ),
                        ),
                        const SizedBox(height: 5),
                        Text(
                          'Instrucciones del proyecto',
                          style: TextStyle(
                            color: palette.textPrimary,
                            fontWeight: FontWeight.w600,
                            fontSize: 13,
                          ),
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: _instructionsController,
                          enabled: !_isCreating,
                          minLines: 4,
                          maxLines: 8,
                          maxLength: 10000,
                          keyboardType: TextInputType.multiline,
                          textCapitalization: TextCapitalization.sentences,
                          style: TextStyle(
                            color: palette.textPrimary,
                            fontSize: 13,
                            height: 1.45,
                          ),
                          decoration: fieldDecoration(
                            'Instrucciones',
                            'Define el tono, reglas, stack técnico o formato que Numination debe seguir siempre en este proyecto...',
                          ).copyWith(
                            alignLabelWithHint: true,
                            counterStyle: TextStyle(
                              color: palette.textSecondary,
                              fontSize: 10,
                            ),
                          ),
                        ),
                        const SizedBox(height: 20),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                'Conocimiento y archivos',
                                style: TextStyle(
                                  color: palette.textPrimary,
                                  fontWeight: FontWeight.w600,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                            Text(
                              _knowledgeFiles.length.toString() + '/8',
                              style: TextStyle(
                                color: palette.textSecondary,
                                fontSize: 11,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 9),
                        CustomPaint(
                          painter: _DashedOutlinePainter(
                            color: palette.border,
                            radius: 12,
                          ),
                          child: Material(
                            color: palette.surfaceAlt.withValues(alpha: .35),
                            borderRadius: BorderRadius.circular(12),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(12),
                              onTap: _isCreating || _isPickingKnowledgeFiles
                                  ? null
                                  : _pickKnowledgeFiles,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 18,
                                  vertical: 24,
                                ),
                                child: Column(
                                  children: [
                                    Row(
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      children: [
                                        Icon(
                                          LucideIcons.upload,
                                          color: palette.textSecondary,
                                          size: 18,
                                        ),
                                        const SizedBox(width: 12),
                                        Icon(
                                          LucideIcons.paperclip,
                                          color: palette.textSecondary,
                                          size: 18,
                                        ),
                                        const SizedBox(width: 12),
                                        Icon(
                                          LucideIcons.fileText,
                                          color: palette.textSecondary,
                                          size: 18,
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 12),
                                    Text(
                                      _isPickingKnowledgeFiles
                                          ? 'Abriendo selector de archivos…'
                                          : 'Haz clic para seleccionar archivos',
                                      style: TextStyle(
                                        color: palette.textPrimary,
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      'Texto, código, Markdown, CSV, JSON y YAML · Hasta 1 MB por archivo',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        color: palette.textSecondary,
                                        fontSize: 11,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                        if (_knowledgeFiles.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          ..._knowledgeFiles.map(
                            (file) => Container(
                              margin: const EdgeInsets.only(bottom: 7),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 11,
                                vertical: 8,
                              ),
                              decoration: BoxDecoration(
                                color: palette.surfaceAlt,
                                borderRadius: BorderRadius.circular(9),
                                border: Border.all(color: palette.border),
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    LucideIcons.fileCode2,
                                    size: 17,
                                    color: palette.accent,
                                  ),
                                  const SizedBox(width: 9),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          file.name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: palette.textPrimary,
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        Text(
                                          (file.extension ?? 'Referencia').toUpperCase(),
                                          style: TextStyle(
                                            color: palette.textSecondary,
                                            fontSize: 10,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: 'Quitar archivo',
                                    visualDensity: VisualDensity.compact,
                                    onPressed: _isCreating
                                        ? null
                                        : () => _removeKnowledgeFile(file),
                                    icon: const Icon(
                                      LucideIcons.x,
                                      size: 16,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                        const SizedBox(height: 18),
                        Divider(color: palette.border, height: 1),
                        const SizedBox(height: 15),
                        Row(
                          children: [
                            Icon(
                              LucideIcons.folderOpen,
                              size: 18,
                              color: palette.textSecondary,
                            ),
                            const SizedBox(width: 9),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Importar carpeta local (opcional)',
                                    style: TextStyle(
                                      color: palette.textPrimary,
                                      fontWeight: FontWeight.w600,
                                      fontSize: 12,
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    _localDirectoryPath == null
                                        ? 'Puedes vincular una carpeta de este equipo al proyecto.'
                                        : _folderDisplayName(_localDirectoryPath!),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: palette.textSecondary,
                                      fontSize: 11,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            OutlinedButton.icon(
                              onPressed: _isCreating ? null : _chooseLocalFolder,
                              icon: const Icon(
                                LucideIcons.folderOpen,
                                size: 16,
                              ),
                              label: Text(
                                _localDirectoryPath == null
                                    ? 'Elegir carpeta'
                                    : 'Cambiar',
                              ),
                            ),
                            if (_localDirectoryPath != null)
                              IconButton(
                                tooltip: 'Quitar carpeta',
                                onPressed: _isCreating
                                    ? null
                                    : () => setState(
                                          () => _localDirectoryPath = null,
                                        ),
                                icon: const Icon(LucideIcons.x, size: 16),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  if (_errorText != null) ...[
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.redAccent.withValues(alpha: .08),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: Colors.redAccent.withValues(alpha: .3),
                        ),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Icon(
                            LucideIcons.triangleAlert,
                            color: Colors.redAccent,
                            size: 17,
                          ),
                          const SizedBox(width: 9),
                          Expanded(
                            child: Text(
                              _errorText!,
                              style: const TextStyle(
                                color: Colors.redAccent,
                                fontSize: 12,
                                height: 1.4,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 18),
                  Row(
                    children: [
                      OutlinedButton(
                        onPressed: _isCreating
                            ? null
                            : () => Navigator.maybePop(context),
                        child: const Text('Cancelar'),
                      ),
                      const Spacer(),
                      FilledButton.icon(
                        onPressed: _isCreating ? null : _createProject,
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(148, 46),
                          backgroundColor: palette.textPrimary,
                          foregroundColor: palette.background,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        icon: _isCreating
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(LucideIcons.check, size: 17),
                        label: Text(
                          _isCreating
                              ? _localDirectoryPath != null
                                  ? 'Importando ' + _importProgress.toString() + '…'
                                  : 'Creando proyecto…'
                              : 'Crear proyecto',
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    return Theme(
      data: buildTheme(palette),
      child: widget.modal && desktop
          ? Dialog(
              backgroundColor: palette.surface,
              surfaceTintColor: Colors.transparent,
              insetPadding: const EdgeInsets.symmetric(
                horizontal: 24,
                vertical: 24,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(color: palette.border),
              ),
              child: SizedBox(
                width: dialogWidth,
                height: dialogHeight,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: scaffold,
                ),
              ),
            )
          : scaffold,
    );
  }


}

class _DashedOutlinePainter extends CustomPainter {
  const _DashedOutlinePainter({
    required this.color,
    required this.radius,
  });

  final Color color;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final rect = Offset.zero & size;
    final path = Path()
      ..addRRect(
        RRect.fromRectAndRadius(rect.deflate(.5), Radius.circular(radius)),
      );
    for (final metric in path.computeMetrics()) {
      var distance = 0.0;
      while (distance < metric.length) {
        final end = (distance + 6.0).clamp(0.0, metric.length).toDouble();
        canvas.drawPath(metric.extractPath(distance, end), paint);
        distance += 11.0;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DashedOutlinePainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.radius != radius;
}
