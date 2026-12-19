import 'dart:async';
import 'dart:math';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_flutter/lucide_flutter.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_all/webview_all.dart';

import '../../core/adaptive_bottom_sheet.dart';
import '../../core/auth_controller.dart';
import '../../core/api.dart';
import '../../core/error_messages.dart';
import '../../core/env.dart';
import '../../core/local_project_sync.dart';
import '../../core/i18n.dart';
import '../../core/models.dart';
import '../../core/theme.dart';
import '../../core/theme_controller.dart';
import '../widgets/ai_response.dart';
import 'coder_editor_screen.dart';
import 'coder_diff_dialog.dart';
import 'custom_strings.dart';
import 'settings_screen.dart';
import 'projects_screen.dart';
import 'plans_screen.dart';
import '../widgets/numi_skeleton.dart';
import '../widgets/numi_loading_animation.dart';

String _coderProviderLabel(String? provider) => switch (provider) {
  'nvidia-coder' => 'Nemotron Coder',
  'codestral' => 'Codestral',
  'pollinations-coder' => 'Qwen Coder',
  'openrouter-coder' => 'OpenRouter Coder',
  _ => 'Numination Coder',
};

bool _isDesktopCoder(BuildContext context) {
  final phonePlatform =
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);
  final desktopPlatform =
      defaultTargetPlatform == TargetPlatform.windows ||
      defaultTargetPlatform == TargetPlatform.linux ||
      defaultTargetPlatform == TargetPlatform.macOS;
  return desktopPlatform ||
      (!phonePlatform && MediaQuery.sizeOf(context).width >= 1100);
}

class CoderPreviewState {
  final bool ready;
  final String? url;
  final String? message;

  const CoderPreviewState({this.ready = false, this.url, this.message});
}

class CoderPreviewNotifier extends Notifier<CoderPreviewState> {
  CoderPreviewNotifier(this.projectId);

  final String projectId;

  @override
  CoderPreviewState build() => const CoderPreviewState();

  void setPreview({required bool ready, String? url, String? message}) {
    state = CoderPreviewState(ready: ready, url: url, message: message);
  }

  void clear() {
    state = const CoderPreviewState();
  }
}

final coderPreviewProvider =
    NotifierProvider.family<CoderPreviewNotifier, CoderPreviewState, String>(
      CoderPreviewNotifier.new,
    );

class CoderChatScreen extends ConsumerStatefulWidget {
  const CoderChatScreen({
    super.key,
    required this.projectId,
    required this.projectName,
    this.chatId,
    this.localDirectoryPath,
    this.initialPrompt,
  });

  final String projectId;
  final String projectName;
  final String? chatId;
  final String? localDirectoryPath;
  final String? initialPrompt;

  @override
  ConsumerState<CoderChatScreen> createState() => _CoderChatScreenState();
}

class _CoderMessage {
  final String text;
  final bool fromUser;
  final String? id;
  final bool animateCharacters;

  _CoderMessage({
    required this.text,
    required this.fromUser,
    this.id,
    this.animateCharacters = false,
  });
}

class _CoderAttachment {
  final String name;
  final String content;
  final int sizeBytes;

  const _CoderAttachment({
    required this.name,
    required this.content,
    required this.sizeBytes,
  });
}

class _CoderChatScreenState extends ConsumerState<CoderChatScreen> {
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  final _messageController = TextEditingController();
  final _messageFocusNode = FocusNode();
  final _scrollController = ScrollController();
  final stt.SpeechToText _speech = stt.SpeechToText();

  final List<_CoderMessage> _messages = [];
  final List<_CoderAttachment> _pendingAttachments = [];
  final Set<String> _expandedFolders = <String>{};

  String _textBeforeListening = '';

  List<FileItem> _files = [];
  String? _chatId;
  String? _errorText;
  String? _savedZipPath;
  String? _coderProvider;
  String? _drawerAccountName;
  String? _drawerAvatarUrl;

  bool _loadingFiles = true;
  bool _loadingMessages = false;
  int _messageLoadRevision = 0;
  bool _isSending = false;
  bool _hasCompletedCoderTurn = false;
  bool _showDesktopEditor = false;
  bool _openingPreview = false;
  bool _isListening = false;
  bool _speechAvailable = false;
  String? _localDirectoryPath;
  bool _showFiles = false;
  bool _showDesktopExplorer = false;
  bool _desktopCodeMode = false;
  bool _previewAsMobile = false;
  double _previewZoom = 1;
  int _desktopPreviewRevision = 0;
  final List<FileItem> _desktopOpenFiles = <FileItem>[];
  FileItem? _desktopSelectedFile;
  int _mobileCoderTab = 0;
  FileItem? _mobileSelectedFile;
  bool _overthink = false;
  bool _approvalRequired = false;
  bool _hasChanges = false;
  CoderChangeProposal? _pendingChangeProposal;
  bool _loadingProposal = false;
  bool _proposalDialogOpen = false;
  bool _proposalAppliedForCurrentResponse = false;
  final List<String> _lastChangedPaths = [];
  final List<String> _lastDeletedPaths = [];
  final Map<String, String?> _diffOriginalContent = {};
  bool _githubActionBusy = false;
  String? _githubOwner;
  String? _githubRepo;
  String? _githubBaseBranch;
  String? _publishedBranch;

  ApiCancelToken? _generationToken;

  Future<void> _initializeCoderConversation() async {
    try {
      await _refreshPendingProposal(openDialog: true);
    } catch (_) {
      // A pending proposal lookup must not discard a handed-off user request.
    }
    final prompt = widget.initialPrompt?.trim();
    if (!mounted || prompt == null || prompt.isEmpty || _isSending) return;
    _messageController.text = prompt;
    await _sendMessage();
  }

  @override
  void initState() {
    super.initState();
    _chatId = widget.chatId;
    _localDirectoryPath = widget.localDirectoryPath;
    if (_localDirectoryPath == null) unawaited(_restoreLocalDirectory());
    _loadingMessages = _chatId != null && _chatId!.isNotEmpty;
    unawaited(_loadDrawerAccount());
    _loadFiles();
    _loadMessages();
    _loadPreviewLink();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_initializeCoderConversation());
    });
    _initSpeech();
  }

  @override
  void dispose() {
    _generationToken?.cancel();
    _speech.stop();
    _messageController.dispose();
    _messageFocusNode.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _loadDrawerAccount() async {
    String? name;
    String? avatar;
    try {
      final response = await ApiClient.get('/auth/me');
      final data = ApiClient.decode(response) as Map<String, dynamic>;
      final user = data['user'];
      if (user is Map) {
        name = user['displayName']?.toString();
        avatar = Env.normalizeSupabaseStorageUrl(
          user['avatarUrl']?.toString(),
        );
      }
    } catch (_) {}
    final metadata =
        Supabase.instance.client.auth.currentUser?.userMetadata ?? {};
    name ??= metadata['full_name']?.toString();
    name ??= metadata['name']?.toString();
    avatar ??= Env.normalizeSupabaseStorageUrl(
      metadata['avatarUrl']?.toString() ?? metadata['avatar_url']?.toString(),
    );
    if (!mounted) return;
    setState(() {
      _drawerAccountName = name?.trim().isEmpty == true ? null : name?.trim();
      _drawerAvatarUrl = avatar;
    });
  }

  Future<void> _initSpeech() async {
    _speechAvailable = await _speech.initialize(
      onStatus: (status) {
        if (status == 'done' || status == 'notListening') {
          if (mounted) {
            setState(() => _isListening = false);
          }
        }
      },
      onError: (_) {
        if (mounted) {
          setState(() => _isListening = false);
        }
      },
    );

    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _toggleListening() async {
    if (!_speechAvailable) {
      await _initSpeech();
      if (!_speechAvailable) return;
    }

    if (_isListening) {
      await _speech.stop();

      if (mounted) {
        setState(() => _isListening = false);
      }

      return;
    }

    _textBeforeListening = _messageController.text;

    setState(() => _isListening = true);

    await _speech.listen(
      onResult: (result) {
        if (!mounted) return;

        final recognized = result.recognizedWords.trim();
        final prefix = _textBeforeListening.trim();

        final combined = prefix.isEmpty
            ? recognized
            : (recognized.isEmpty ? prefix : '$prefix $recognized');

        setState(() {
          _messageController.text = combined;
          _messageController.selection = TextSelection.fromPosition(
            TextPosition(offset: _messageController.text.length),
          );
        });
      },
    );
  }

  Future<void> _loadMessages() async {
    final requestedChatId = _chatId;
    if (requestedChatId == null || requestedChatId.isEmpty) return;

    final loadRevision = ++_messageLoadRevision;

    try {
      final response = await ApiClient.get(
        '/chats/${Uri.encodeComponent(requestedChatId)}/messages',
      );

      final data = ApiClient.decode(response) as Map<String, dynamic>;

      final loadedMessages = (data['messages'] as List? ?? [])
          .whereType<Map>()
          .map((row) => Map<String, dynamic>.from(row))
          .map(
            (row) => _CoderMessage(
              text: '${row['content'] ?? ''}',
              fromUser: row['role'] == 'user',
              id: row['id']?.toString(),
            ),
          )
          .where((message) => message.text.isNotEmpty)
          .toList();

      if (!mounted ||
          loadRevision != _messageLoadRevision ||
          _chatId != requestedChatId) {
        return;
      }

      setState(() {
        _messages
          ..clear()
          ..addAll(loadedMessages);
        _hasCompletedCoderTurn =
            loadedMessages.isNotEmpty && !loadedMessages.last.fromUser;
        _showDesktopEditor = false;
        if (!_hasCompletedCoderTurn) _mobileCoderTab = 0;
        _loadingMessages = false;
      });

      _scrollToBottom();
    } catch (_) {
      if (!mounted ||
          loadRevision != _messageLoadRevision ||
          _chatId != requestedChatId) {
        return;
      }

      setState(() {
        _loadingMessages = false;
        _messages.add(
          _CoderMessage(
            text: AppErrorMessages.historyLoadFailed,
            fromUser: false,
          ),
        );
      });
    }
  }

  String _canonicalPreviewUrl(String value) => value.trim();

  Future<Map<String, dynamic>> _requestPreview({
    bool waitForReady = false,
  }) async {
    final response = await ApiClient.postFunction('visual-integ-preview', {
      'action': 'start',
      'projectId': widget.projectId,
    });

    var data = Map<String, dynamic>.from(ApiClient.decode(response) as Map);

    if (!waitForReady ||
        data['previewReady'] == true ||
        data['status'] != 'starting') {
      return data;
    }

    final deadline = DateTime.now().add(const Duration(seconds: 70));
    while (DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(seconds: 2));
      if (!mounted) return data;

      final statusResponse = await ApiClient.postFunction(
        'visual-integ-preview',
        {'action': 'status', 'projectId': widget.projectId},
      );

      data = Map<String, dynamic>.from(ApiClient.decode(statusResponse) as Map);

      if (data['previewReady'] == true ||
          data['status'] == 'failed' ||
          data['status'] == 'stopped') {
        return data;
      }
    }

    return data;
  }

  Future<void> _loadPreviewLink() async {
    try {
      final data = await _requestPreview();
      final ready = data['previewReady'] == true;
      final rawUrl = data['previewUrl']?.toString().trim();
      final serverMessage = data['message']?.toString().trim();

      final available = ready && rawUrl != null && rawUrl.isNotEmpty;

      if (!mounted) return;

      ref
          .read(coderPreviewProvider(widget.projectId).notifier)
          .setPreview(
            ready: available,
            url: available ? _canonicalPreviewUrl(rawUrl) : null,
            message: available
                ? null
                : (serverMessage != null && serverMessage.isNotEmpty
                      ? serverMessage
                      : AppErrorMessages.previewNotReady),
          );
    } catch (_) {
      if (!mounted) return;

      ref
          .read(coderPreviewProvider(widget.projectId).notifier)
          .setPreview(
            ready: false,
            url: null,
            message: AppErrorMessages.previewLoadFailed,
          );
    }
  }

  Future<void> _restoreLocalDirectory() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedPath = prefs.getString(
        'numination.coder.localDirectory.${widget.projectId}',
      );
      if (!mounted || savedPath == null || savedPath.isEmpty) return;
      setState(() => _localDirectoryPath = savedPath);
    } catch (_) {
      // Local sync is optional for projects not created from a local folder.
    }
  }

  Future<void> _loadFiles({bool preserveLocalChanges = true}) async {
    if (mounted) {
      setState(() {
        _loadingFiles = true;
        _errorText = null;
      });
    }

    try {
      final response = await ApiClient.get(
        '/projects/${Uri.encodeComponent(widget.projectId)}/files',
      );
      final data = ApiClient.decode(response) as Map<String, dynamic>;
      final remoteFiles = (data['files'] as List? ?? [])
          .whereType<Map>()
          .map((row) => FileItem.fromJson(Map<String, dynamic>.from(row)))
          .toList();

      if (!mounted) return;

      // A normal refresh keeps local pending edits; an applied proposal trusts
      // the committed version returned by the server.
      final mergedFiles = preserveLocalChanges
          ? remoteFiles
                .where((file) => !_lastDeletedPaths.contains(file.path))
                .toList()
          : remoteFiles.toList();
      if (preserveLocalChanges) {
        for (final changedPath in _lastChangedPaths) {
          final localFile = _files.where(
            (file) => !file.isDirectory && file.path == changedPath,
          );
          if (localFile.isEmpty) continue;
          final replacement = localFile.first;
          final existingIndex = mergedFiles.indexWhere(
            (file) => !file.isDirectory && file.path == changedPath,
          );
          if (existingIndex >= 0) {
            mergedFiles[existingIndex] = replacement;
          } else {
            mergedFiles.add(replacement);
          }
        }
      }

      final desktopPlatform = Platform.isWindows ||
          Platform.isLinux ||
          Platform.isMacOS ||
          _isDesktopCoder(context);
      FileItem? selectedDesktopFile;
      if (desktopPlatform) {
        final previousPath = _desktopSelectedFile?.path;
        if (previousPath != null) {
          for (final file in mergedFiles) {
            if (!file.isDirectory && file.path == previousPath) {
              selectedDesktopFile = file;
              break;
            }
          }
        }
        if (selectedDesktopFile == null) {
          final candidates = mergedFiles
              .where((file) => !file.isDirectory)
              .toList()
            ..sort(
              (a, b) => a.path.toLowerCase().compareTo(b.path.toLowerCase()),
            );
          if (candidates.isNotEmpty) selectedDesktopFile = candidates.first;
        }
      }

      if (!preserveLocalChanges && desktopPlatform && _lastChangedPaths.isNotEmpty) {
        for (final changedPath in _lastChangedPaths) {
          for (final file in mergedFiles) {
            if (!file.isDirectory && file.path == changedPath) {
              selectedDesktopFile = file;
              break;
            }
          }
          if (selectedDesktopFile != null &&
              _lastChangedPaths.contains(selectedDesktopFile.path)) {
            break;
          }
        }
      }

      setState(() {
        _files = mergedFiles;
        _loadingFiles = false;
        if (desktopPlatform) {
          final openPaths = _desktopOpenFiles.map((file) => file.path).toSet();
          final changedPaths = preserveLocalChanges
              ? <String>{}
              : _lastChangedPaths.toSet();
          _desktopOpenFiles
            ..clear()
            ..addAll(
              mergedFiles.where(
                (file) => !file.isDirectory &&
                    (openPaths.contains(file.path) || changedPaths.contains(file.path)),
              ),
            );
          _desktopSelectedFile = selectedDesktopFile;
        }
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loadingFiles = false;
        _errorText = AppErrorMessages.filesLoadFailed;
      });
    }
  }


  Future<void> _attachFile() async {
    final picked = await FilePicker.pickFile();

    if (picked == null || picked.path == null) return;

    try {
      const extensions = <String>{
        'txt',
        'md',
        'dart',
        'py',
        'js',
        'jsx',
        'ts',
        'tsx',
        'json',
        'yaml',
        'yml',
        'html',
        'css',
        'xml',
        'sql',
        'sh',
        'kt',
        'java',
        'go',
        'rs',
        'swift',
        'env',
        'toml',
        'gradle',
        'properties',
        'c',
        'h',
        'cpp',
        'php',
      };

      if (!extensions.contains((picked.extension ?? '').toLowerCase())) {
        throw Exception(
          'Por ahora Coder admite archivos de texto y código en la vista previa.',
        );
      }

      final file = File(picked.path!);
      final size = await file.length();

      if (size <= 0 || size > 1024 * 1024) {
        throw Exception('El archivo debe pesar entre 1 byte y 1 MB.');
      }

      final content = await file.readAsString();

      if (content.length > 100000) {
        throw Exception('El archivo es demasiado largo para adjuntarlo.');
      }

      if (!mounted) return;

      setState(() {
        _pendingAttachments.add(
          _CoderAttachment(
            name: picked.name,
            content: content,
            sizeBytes: size,
          ),
        );
      });
    } catch (e) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(AppErrorMessages.fromException(e))),
      );
    }
  }

  Future<void> _openAddMenu() async {
    await showAdaptiveBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (sheetContext, setSheetState) {
            return SafeArea(
              child: ListView(
                shrinkWrap: true,
                children: [
                  ListTile(
                    leading: const Icon(LucideIcons.paperclip),
                    title: const Text('Añadir archivos'),
                    subtitle: const Text(
                      'Se mantienen como vista previa hasta enviar',
                    ),
                    onTap: () {
                      Navigator.pop(sheetContext);
                      _attachFile();
                    },
                  ),
                  ListTile(
                    leading: const Icon(LucideIcons.messageCircle),
                    title: const Text('Cambiar a chat'),
                    trailing: const Icon(LucideIcons.chevronRight),
                    onTap: () {
                      Navigator.pop(sheetContext);
                      Navigator.of(context).maybePop();
                    },
                  ),
                  ListTile(
                    leading: const Icon(LucideIcons.link2),
                    title: const Text('Usar GitHub en este prompt'),
                    subtitle: const Text(
                      'Insertar @github para leer código del repositorio',
                    ),
                    onTap: () {
                      Navigator.pop(sheetContext);
                      _insertGitHubMention();
                    },
                  ),
                  ListTile(
                    enabled: _hasChanges && !_githubActionBusy,
                    leading: const Icon(LucideIcons.gitBranch),
                    title: const Text('Publicar cambios en GitHub'),
                    subtitle: Text(
                      _hasChanges
                          ? 'Crear rama nueva; la rama base queda intacta'
                          : 'Genera cambios en Coder primero',
                    ),
                    onTap: () {
                      Navigator.pop(sheetContext);
                      _publishChangesToGitHub();
                    },
                  ),
                  ListTile(
                    enabled: _publishedBranch != null && !_githubActionBusy,
                    leading: const Icon(LucideIcons.playCircle),
                    title: const Text('Ejecutar pruebas en GitHub Actions'),
                    subtitle: Text(
                      _publishedBranch == null
                          ? 'Publica una rama para ejecutar sus pruebas'
                          : 'Rama: $_publishedBranch',
                    ),
                    onTap: () {
                      Navigator.pop(sheetContext);
                      _runGitHubWorkflow();
                    },
                  ),
                  ListTile(
                    enabled:
                        _githubOwner != null &&
                        _githubRepo != null &&
                        !_githubActionBusy,
                    leading: const Icon(LucideIcons.activity),
                    title: const Text('Consultar resultado de pruebas'),
                    subtitle: const Text(
                      'Ver estado y abrir una ejecución de GitHub Actions',
                    ),
                    onTap: () {
                      Navigator.pop(sheetContext);
                      _checkGitHubRuns();
                    },
                  ),
                  SwitchListTile(
                    secondary: const Icon(LucideIcons.brain),
                    title: const Text('Sobrepensar'),
                    subtitle: const Text(
                      'Revisión más profunda antes de aplicar cambios',
                    ),
                    value: _overthink,
                    onChanged: (value) {
                      setState(() => _overthink = value);
                      setSheetState(() {});
                    },
                  ),
                  const SizedBox(height: 8),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _openWorkFiles() async {
    await showAdaptiveBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              title: const Text('Archivos del proyecto'),
              trailing: Text('${_files.length}'),
            ),
            if (_files.isEmpty)
              const ListTile(
                title: Text('Este proyecto todavía no tiene archivos.'),
              ),
            for (final file in _files)
              ListTile(
                leading: Icon(
                  file.isDirectory ? LucideIcons.folder : LucideIcons.fileCode2,
                ),
                title: Text(
                  file.path,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                enabled: !file.isDirectory,
                onTap: file.isDirectory
                    ? null
                    : () {
                        Navigator.pop(sheetContext);
                        _previewFile(file);
                      },
              ),
          ],
        ),
      ),
    );
  }

  void _cancelGeneration() {
    _generationToken?.cancel();
  }

  String get _changesPath =>
      '/projects/${Uri.encodeComponent(widget.projectId)}/changes';

  bool _isPendingStatus(dynamic value) {
    final status = value?.toString().toLowerCase().replaceAll('-', '_') ?? '';
    return status.isEmpty ||
        status == 'pending' ||
        status == 'pending_approval' ||
        status == 'awaiting_approval' ||
        status == 'awaiting_review' ||
        status == 'proposed' ||
        status == 'created';
  }

  List<dynamic> _proposalRows(dynamic payload) {
    if (payload is List) return payload;
    if (payload is! Map) return const [];
    for (final key in ['changes', 'changeSets', 'proposals', 'items']) {
      final value = payload[key];
      if (value is List && value.isNotEmpty) return value;
    }
    final proposal = payload['pendingChangeSet'] ?? payload['proposal'];
    if (proposal is Map) return [proposal];
    if (payload['changeSetId'] != null || payload['id'] != null) {
      return [payload];
    }
    return const [];
  }

  String? _rowId(dynamic row) {
    if (row is! Map) return null;
    final value = row['changeSetId'] ?? row['id'];
    final id = value?.toString();
    return id == null || id.isEmpty || id == 'null' ? null : id;
  }

  Map<String, String> _proposalFiles(dynamic value) {
    final result = <String, String>{};
    if (value is Map) {
      for (final entry in value.entries) {
        final path = entry.key.toString();
        final file = entry.value;
        final content = file is Map
            ? file['content'] ?? file['proposedContent'] ?? file['newContent']
            : file;
        if (path.isNotEmpty && content != null) result[path] = '$content';
      }
    } else if (value is List) {
      for (final item in value) {
        if (item is! Map) continue;
        final path = (item['path'] ?? item['name'] ?? '').toString();
        final content =
            item['content'] ?? item['proposedContent'] ?? item['newContent'];
        if (path.isNotEmpty && content != null) result[path] = '$content';
      }
    }
    return result;
  }

  List<String> _proposalDeleted(dynamic value) {
    if (value is! List) return const [];
    return value
        .map(
          (item) => item is Map
              ? (item['path'] ?? item['name'] ?? '').toString()
              : item.toString(),
        )
        .where((path) => path.isNotEmpty && path != 'null')
        .toSet()
        .toList(growable: false);
  }

  CoderChangeProposal _parseProposal(String id, dynamic payload) {
    final root = payload is Map
        ? Map<String, dynamic>.from(payload)
        : <String, dynamic>{};
    final data = root['changeSet'] is Map
        ? Map<String, dynamic>.from(root['changeSet'] as Map)
        : root['proposal'] is Map
        ? Map<String, dynamic>.from(root['proposal'] as Map)
        : root;
    final proposed = _proposalFiles(data['files']);
    final original = _proposalFiles(data['baseFiles']);
    final deleted = _proposalDeleted(data['deleted'] ?? data['deletedFiles']);
    final paths = <String>{...proposed.keys, ...deleted};
    final diffs = paths.toList()..sort();
    return CoderChangeProposal(
      id: id,
      status: data['status']?.toString() ?? 'pending',
      response: data['response']?.toString() ?? '',
      files: diffs
          .map(
            (path) => CoderFileDiff(
              path: path,
              before: original[path],
              after: deleted.contains(path) ? null : proposed[path],
            ),
          )
          .toList(growable: false),
    );
  }

  Future<CoderChangeProposal?> _fetchProposal(String id) async {
    final response = await ApiClient.get(
      '$_changesPath/${Uri.encodeComponent(id)}',
    );
    return _parseProposal(id, ApiClient.decode(response));
  }

  Future<CoderChangeProposal?> _refreshPendingProposal({
    bool openDialog = false,
  }) async {
    if (_loadingProposal) return _pendingChangeProposal;
    _loadingProposal = true;
    try {
      final response = await ApiClient.get(_changesPath);
      final payload = ApiClient.decode(response);
      final rows = _proposalRows(payload);
      dynamic pendingRow;
      for (final row in rows.reversed) {
        if (_rowId(row) != null &&
            _isPendingStatus(row is Map ? row['status'] : null)) {
          pendingRow = row;
          break;
        }
      }
      final id = _rowId(pendingRow);
      final proposal = id == null ? null : await _fetchProposal(id);
      if (!mounted) return proposal;
      setState(() => _pendingChangeProposal = proposal);
      if (openDialog && proposal != null) unawaited(_showProposal(proposal));
      return proposal;
    } on ApiException catch (error) {
      if (error.statusCode == 404) return null;
      rethrow;
    } finally {
      _loadingProposal = false;
    }
  }

  Future<void> _showProposal(CoderChangeProposal proposal) async {
    if (_proposalDialogOpen || !mounted) return;
    _proposalDialogOpen = true;
    try {
      await showCoderDiffDialog(
        context,
        proposal: proposal,
        onApply: () => _applyProposal(proposal),
        onDiscard: () => _discardProposal(proposal),
      );
    } finally {
      _proposalDialogOpen = false;
    }
  }

  Future<String?> _applyProposal(CoderChangeProposal proposal) async {
    final path = '$_changesPath/${Uri.encodeComponent(proposal.id)}/apply';
    try {
      final response = await ApiClient.post(path, {'confirmed': true});
      ApiClient.decode(response);
    } on ApiException catch (error) {
      if (error.statusCode == 409 && error.code == 'VERSION_CONFLICT') {
        if (mounted) {
          setState(() {
            _pendingChangeProposal = null;
            _lastChangedPaths.clear();
            _lastDeletedPaths.clear();
            _diffOriginalContent.clear();
            _hasChanges = false;
            _publishedBranch = null;
          });
          await _loadFiles(preserveLocalChanges: false);
        }
        return 'El proyecto cambió desde que se creó la propuesta. No se aplicó ningún archivo; genera una propuesta nueva.';
      }
      if (error.statusCode == 410) {
        if (mounted) setState(() => _pendingChangeProposal = null);
        return 'La propuesta caducó. Genera una nueva solicitud para revisar los cambios.';
      }
      return error.message;
    } catch (_) {
      return AppErrorMessages.connectionFailure;
    }

    if (!mounted) return null;
    final changedPaths = proposal.files
        .where((file) => !file.isDeleted)
        .map((file) => file.path)
        .toList(growable: false);
    final deletedPaths = proposal.files
        .where((file) => file.isDeleted)
        .map((file) => file.path)
        .toList(growable: false);
    setState(() {
      _pendingChangeProposal = null;
      _lastChangedPaths
        ..clear()
        ..addAll(changedPaths);
      _lastDeletedPaths
        ..clear()
        ..addAll(deletedPaths);
      _hasChanges = changedPaths.isNotEmpty || deletedPaths.isNotEmpty;
      _publishedBranch = null;
    });
    await _loadFiles(preserveLocalChanges: false);
    await _loadPreviewLink();
    final localPath = _localDirectoryPath;
    if (localPath != null && _hasChanges) {
      try {
        await LocalProjectSyncService.syncChangesToLocal(
          directoryPath: localPath,
          cloudFiles: _files,
          changedPaths: changedPaths,
          deletedPaths: deletedPaths,
        );
      } catch (error) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('${AppLocale.t('local_sync_error')} $error'),
            ),
          );
        }
      }
    }
    _proposalAppliedForCurrentResponse = true;
    return null;
  }

  Future<String?> _discardProposal(CoderChangeProposal proposal) async {
    try {
      final response = await ApiClient.post(
        '$_changesPath/${Uri.encodeComponent(proposal.id)}/discard',
        {'confirmed': true},
      );
      ApiClient.decode(response);
      if (mounted && _pendingChangeProposal?.id == proposal.id) {
        setState(() => _pendingChangeProposal = null);
      }
      return null;
    } on ApiException catch (error) {
      if (error.statusCode == 410) {
        if (mounted) setState(() => _pendingChangeProposal = null);
        return null;
      }
      return error.message;
    } catch (_) {
      return AppErrorMessages.connectionFailure;
    }
  }

  String _newCoderExecutionId() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes
        .map((value) => value.toRadixString(16).padLeft(2, '0'))
        .join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }

  Future<void> _runCoderCommands(dynamic rawCommands) async {
    final localPath = _localDirectoryPath?.trim() ?? '';
    if (localPath.isEmpty ||
        !(Platform.isLinux || Platform.isWindows || Platform.isMacOS)) {
      return;
    }
    if (rawCommands is! List || rawCommands.isEmpty) return;

    const allowed = <String>{
      'flutter',
      'dart',
      'npm',
      'pnpm',
      'yarn',
      'node',
      'python',
      'python3',
      'pip',
      'pip3',
      'git',
      'gradle',
      'java',
      'cmake',
      'make',
      'cargo',
      'rustc',
      'go',
      'dotnet',
      'swift',
      'xcodebuild',
      'deno',
      'bun',
      './gradlew',
      'gradlew.bat',
    };
    const blockedGit = <String>{
      'push',
      'reset',
      'clean',
      'rebase',
      'filter-branch',
      'gc',
      'prune',
    };
    final rootDirectory = Directory(localPath);
    if (!await rootDirectory.exists()) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('La carpeta local de Coder ya no existe.'),
          ),
        );
      }
      return;
    }
    final root = await rootDirectory.resolveSymbolicLinks();

    for (final raw in rawCommands) {
      if (!mounted || raw is! Map) return;
      final command = Map<String, dynamic>.from(raw);
      final executable = command['executable']?.toString().trim() ?? '';
      final args = (command['args'] as List? ?? const <dynamic>[])
          .map((value) => value.toString())
          .toList();
      final relativeCwd = command['cwd']?.toString().trim().isNotEmpty == true
          ? command['cwd'].toString().trim()
          : '.';
      final label = command['summary']?.toString().trim().isNotEmpty == true
          ? command['summary'].toString().trim()
          : 'Comando solicitado por Coder';
      final timeoutMs =
          (command['timeoutMs'] as num?)?.toInt().clamp(1000, 120000).toInt() ??
          120000;

      final normalizedCwd = relativeCwd.replaceAll('\\', '/');
      final cwdParts = normalizedCwd.split('/');
      final invalidCwd =
          normalizedCwd.startsWith('/') ||
          RegExp(r'^[A-Za-z]:').hasMatch(normalizedCwd) ||
          cwdParts.any(
            (part) => part == '..' || part.isEmpty && normalizedCwd != '.',
          );
      final hasNul = args.any(
        (arg) => arg.contains('\u0000') || arg.length > 2000,
      );
      final hasShellControl =
          Platform.isWindows &&
          (args.any((arg) => RegExp(r'["&|<>^%!()\r\n]').hasMatch(arg)) ||
              RegExp(r'["&|<>^%!()\r\n]').hasMatch(executable));
      final firstArg = args.isEmpty ? '' : args.first.toLowerCase();
      final unsafeInterpreter =
          (executable == 'python' || executable == 'python3') &&
              firstArg == '-c' ||
          executable == 'node' && (firstArg == '-e' || firstArg == '--eval') ||
          executable == 'git' && blockedGit.contains(firstArg) ||
          executable == 'npm' &&
              (firstArg == 'publish' || firstArg == 'unpublish');

      if (!allowed.contains(executable) ||
          args.length > 80 ||
          hasNul ||
          invalidCwd ||
          hasShellControl ||
          unsafeInterpreter) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'Comando bloqueado por la política local: $executable',
              ),
            ),
          );
        }
        return;
      }

      final workingDirectory = Directory(
        '$root${Platform.pathSeparator}${normalizedCwd == '.' ? '' : normalizedCwd.replaceAll('/', Platform.pathSeparator)}',
      );
      if (!await workingDirectory.exists()) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('No existe el directorio de trabajo: $relativeCwd'),
            ),
          );
        }
        return;
      }
      final resolvedCwd = await workingDirectory.resolveSymbolicLinks();
      if (resolvedCwd != root &&
          !resolvedCwd.startsWith('$root${Platform.pathSeparator}')) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'El comando intenta salir de la carpeta del proyecto.',
              ),
            ),
          );
        }
        return;
      }

      final commandPreview = [executable, ...args].join(' ');
      final approved = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Permitir comando local'),
          content: SelectableText(
            '$label\n\n$commandPreview\n\nDirectorio: $relativeCwd\nLímite: ${(timeoutMs / 1000).ceil()} s',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Permitir ejecutar'),
            ),
          ],
        ),
      );
      if (approved != true || !mounted) return;

      final executionId = _newCoderExecutionId();
      final auditBase = <String, dynamic>{
        'executionId': executionId,
        'projectId': widget.projectId,
        if (_chatId != null) 'chatId': _chatId,
        'executable': executable,
        'args': args,
        'cwd': relativeCwd,
      };
      var commandAuditPrepared = false;
      var commandAuditStarted = false;
      Process? runningProcess;
      int? liveCommandMessageIndex;
      try {
        final prepared = ApiClient.decode(
          await ApiClient.post('/ai/agent/execute', {
            ...auditBase,
            'action': 'prepare',
          }),
        );
        if (prepared is! Map || prepared['success'] != true) {
          throw ApiException(403, 'Supabase no autorizó el comando.');
        }
        commandAuditPrepared = true;

        final safeEnvironment = <String, String>{};
        const safeEnvironmentKeys = <String>{
          'PATH',
          'HOME',
          'USERPROFILE',
          'SYSTEMROOT',
          'WINDIR',
          'TEMP',
          'TMP',
          'LOCALAPPDATA',
          'APPDATA',
          'ANDROID_HOME',
          'ANDROID_SDK_ROOT',
          'JAVA_HOME',
          'FLUTTER_ROOT',
          'PUB_CACHE',
          'PATHEXT',
          'COMSPEC',
        };
        for (final entry in Platform.environment.entries) {
          if (safeEnvironmentKeys.contains(entry.key.toUpperCase())) {
            safeEnvironment[entry.key] = entry.value;
          }
        }

        final Process process;
        if (Platform.isWindows) {
          final commandLine = [
            executable,
            ...args,
          ].map((value) => '"$value"').join(' ');
          process = await Process.start(
            Platform.environment['ComSpec'] ?? 'cmd.exe',
            ['/d', '/s', '/c', '"$commandLine"'],
            workingDirectory: resolvedCwd,
            runInShell: false,
            environment: safeEnvironment,
            includeParentEnvironment: false,
          );
        } else {
          process = await Process.start(
            executable,
            args,
            workingDirectory: resolvedCwd,
            runInShell: false,
            environment: safeEnvironment,
            includeParentEnvironment: false,
          );
        }
        runningProcess = process;
        try {
          ApiClient.decode(
            await ApiClient.post('/ai/agent/execute', {
              ...auditBase,
              'action': 'started',
            }),
          );
          commandAuditStarted = true;
        } catch (_) {
          process.kill();
          rethrow;
        }

        final stdoutBuffer = StringBuffer();
        final stderrBuffer = StringBuffer();
        final startedAt = DateTime.now();
        String redactOutput(String value) => value
            .replaceAll(
              RegExp(
                r'(sk-[A-Za-z0-9_-]{12,}|gh[pousr]_[A-Za-z0-9]{20,}|Bearer\s+[A-Za-z0-9._-]{16,})',
                caseSensitive: false,
              ),
              '[REDACTED]',
            )
            .replaceAll(
              RegExp(
                r'((?:API_KEY|ACCESS_TOKEN|PASSWORD|SECRET)\s*[:=]\s*)[^\s]+',
                caseSensitive: false,
              ),
              r'$1[REDACTED]',
            );
        final commandMessageIndex = _messages.length;
        liveCommandMessageIndex = commandMessageIndex;
        setState(
          () => _messages.add(
            _CoderMessage(
              text: 'Comando: $commandPreview\nEstado: ejecutándose...',
              fromUser: false,
            ),
          ),
        );
        var lastUiUpdate = DateTime.fromMillisecondsSinceEpoch(0);
        void publishCommandOutput({bool force = false}) {
          if (!mounted || commandMessageIndex >= _messages.length) return;
          final now = DateTime.now();
          if (!force && now.difference(lastUiUpdate).inMilliseconds < 80) {
            return;
          }
          lastUiUpdate = now;
          final output = [
            'Comando: $commandPreview',
            'Estado: ejecutándose...',
            if (stdoutBuffer.isNotEmpty)
              '\nSalida:\n${redactOutput(stdoutBuffer.toString())}',
            if (stderrBuffer.isNotEmpty)
              '\nErrores:\n${redactOutput(stderrBuffer.toString())}',
          ].join('\n');
          setState(() {
            _messages[commandMessageIndex] = _CoderMessage(
              text: output,
              fromUser: false,
            );
          });
          _scrollToBottom();
        }

        void appendLimited(StringBuffer buffer, String chunk) {
          final remaining = 20000 - buffer.length;
          if (remaining > 0) {
            buffer.write(
              chunk.length <= remaining ? chunk : chunk.substring(0, remaining),
            );
            publishCommandOutput();
          }
        }

        final stdoutSub = process.stdout
            .transform(utf8.decoder)
            .listen((chunk) => appendLimited(stdoutBuffer, chunk));
        final stderrSub = process.stderr
            .transform(utf8.decoder)
            .listen((chunk) => appendLimited(stderrBuffer, chunk));
        var exitCode = -1;
        try {
          exitCode = await process.exitCode.timeout(
            Duration(milliseconds: timeoutMs),
            onTimeout: () {
              process.kill();
              return -1;
            },
          );
        } finally {
          await stdoutSub.cancel();
          await stderrSub.cancel();
        }
        final durationMs = DateTime.now().difference(startedAt).inMilliseconds;
        final stdoutText = stdoutBuffer.toString();
        final stderrText = stderrBuffer.toString();
        ApiClient.decode(
          await ApiClient.post('/ai/agent/execute', {
            ...auditBase,
            'action': 'finish',
            'stdout': stdoutText,
            'stderr': stderrText,
            'exitCode': exitCode,
            'durationMs': durationMs,
          }),
        );
        runningProcess = null;

        if (!mounted) return;
        final output = [
          'Comando: $commandPreview',
          'Estado: ${exitCode == 0
              ? 'completado'
              : exitCode == -1
              ? 'tiempo agotado o interrumpido'
              : 'falló ($exitCode)'}',
          if (stdoutText.isNotEmpty) '\nSalida:\n${redactOutput(stdoutText)}',
          if (stderrText.isNotEmpty) '\nErrores:\n${redactOutput(stderrText)}',
        ].join('\n');
        setState(() {
          if (commandMessageIndex < _messages.length) {
            _messages[commandMessageIndex] = _CoderMessage(
              text: output,
              fromUser: false,
            );
          }
        });
        _scrollToBottom();
        if (exitCode != 0) return;
      } catch (error) {
        runningProcess?.kill();
        if (commandAuditPrepared) {
          try {
            await ApiClient.post('/ai/agent/execute', {
              ...auditBase,
              'action': commandAuditStarted ? 'finish' : 'cancel',
              if (commandAuditStarted) 'stdout': '',
              if (commandAuditStarted) 'stderr': error.toString(),
              if (commandAuditStarted) 'exitCode': -1,
              if (commandAuditStarted) 'durationMs': 0,
            });
          } catch (_) {}
        }
        if (mounted &&
            liveCommandMessageIndex != null &&
            liveCommandMessageIndex < _messages.length) {
          setState(() {
            _messages[liveCommandMessageIndex!] = _CoderMessage(
              text: 'Comando: $commandPreview\nEstado: falló\n$error',
              fromUser: false,
            );
          });
          _scrollToBottom();
        }
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('No se pudo ejecutar el comando local: $error'),
            ),
          );
        }
        return;
      }
    }
  }

  Future<void> _sendMessage() async {
    final text = _messageController.text.trim();
    final attachments = List<_CoderAttachment>.from(_pendingAttachments);

    if ((text.isEmpty && attachments.isEmpty) || _isSending) {
      return;
    }

    if (_pendingChangeProposal != null) {
      await _showProposal(_pendingChangeProposal!);
      return;
    }
    try {
      final pending = await _refreshPendingProposal();
      if (pending != null) {
        await _showProposal(pending);
        return;
      }
    } on ApiException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'No se pudo revisar la propuesta pendiente: ${error.message}',
            ),
          ),
        );
      }
      return;
    }

    if (!mounted) return;
    if (_approvalRequired) {
      final approved = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Permitir generar una propuesta'),
          content: const Text(
            '¿Permites que Coder prepare una propuesta? Los archivos solo cambiarán después de que revises y confirmes la aplicación.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Permitir y generar'),
            ),
          ],
        ),
      );
      if (approved != true || !mounted) return;
    }

    final prompt = text.isEmpty
        ? 'Revisa los archivos adjuntos y dime qué cambios recomiendas.'
        : text;

    final token = ApiCancelToken();
    final userIndex = _messages.length;

    setState(() {
      _messages.add(
        _CoderMessage(
          text: attachments.isEmpty
              ? prompt
              : '$prompt\n\n${attachments.length} archivo(s) adjunto(s)',
          fromUser: true,
        ),
      );

      _pendingAttachments.clear();
      _messageController.clear();
      _hasCompletedCoderTurn = false;
      _showDesktopEditor = false;
      _mobileCoderTab = 0;
      _isSending = true;
      _generationToken = token;
      _errorText = null;
    });

    _scrollToBottom();

    try {
      if (_chatId == null) {
        final response = await ApiClient.post('/chats', {
          'title': prompt.length > 60
              ? '${prompt.substring(0, 60)}...'
              : prompt,
          'mode': 'coder',
          'projectId': widget.projectId,
        });

        final data = ApiClient.decode(response) as Map<String, dynamic>;

        final chat = Map<String, dynamic>.from(data['chat'] as Map);

        _chatId = '${chat['id']}';
      }

      if (token.isCancelled) {
        throw const ApiRequestCancelled();
      }

      Map<String, dynamic>? queuedResult;
      var streamedText = '';
      int? assistantMessageIndex;
      await for (final event in ApiClient.postQueuedProgress(
        '/ai/coder/queue',
        {
          'prompt': prompt,
          'projectId': widget.projectId,
          'chatId': _chatId,
          'overthink': _overthink,
          'attachments': attachments
              .map((file) => {'name': file.name, 'content': file.content})
              .toList(),
          'localExecutionAvailable':
              (Platform.isLinux || Platform.isWindows || Platform.isMacOS) &&
              (_localDirectoryPath?.trim().isNotEmpty ?? false) &&
              Directory(_localDirectoryPath!.trim()).existsSync(),
        },
        token,
      )) {
        if (!mounted || token.isCancelled) return;
        final eventName = event['event']?.toString();
        final payload = event['data'] is Map
            ? Map<String, dynamic>.from(event['data'] as Map)
            : <String, dynamic>{};
        if (eventName == 'delta') {
          final delta = payload['text']?.toString() ?? '';
          if (delta.isNotEmpty) {
            streamedText += delta;
            setState(() {
              if (assistantMessageIndex == null) {
                assistantMessageIndex = _messages.length;
                _messages.add(
                  _CoderMessage(
                    text: streamedText,
                    fromUser: false,
                    animateCharacters: false,
                  ),
                );
              } else if (assistantMessageIndex! < _messages.length) {
                _messages[assistantMessageIndex!] = _CoderMessage(
                  text: streamedText,
                  fromUser: false,
                  animateCharacters: false,
                );
              }
            });
            _scrollToBottom();
          }
        } else if (eventName == 'done') {
          queuedResult = payload;
        }
      }

      if (queuedResult == null) {
        throw ApiException(502, AppErrorMessages.invalidResponse);
      }
      final data = queuedResult;

      if (!mounted || token.isCancelled) return;

      if (!mounted || token.isCancelled) return;

      _coderProvider = data['provider']?.toString();

      final changed = data['changedFiles'] as List? ?? [];
      final deleted = data['deletedFiles'] as List? ?? [];

      setState(() {
        if (userIndex < _messages.length) {
          final old = _messages[userIndex];

          _messages[userIndex] = _CoderMessage(
            text: old.text,
            fromUser: true,
            id: data['userMessageId']?.toString(),
          );
        }

        final finalResponse = '${data['response'] ?? streamedText}';
        if (assistantMessageIndex != null &&
            assistantMessageIndex! < _messages.length) {
          _messages[assistantMessageIndex!] = _CoderMessage(
            text: finalResponse,
            fromUser: false,
            id: data['assistantMessageId']?.toString(),
            animateCharacters: false,
          );
        } else {
          _messages.add(
            _CoderMessage(
              text: finalResponse,
              fromUser: false,
              id: data['assistantMessageId']?.toString(),
              animateCharacters: false,
            ),
          );
        }
        _hasCompletedCoderTurn = '${data['response'] ?? ''}'.trim().isNotEmpty;
      });
      final changeSetId = data['changeSetId']?.toString();
      CoderChangeProposal? proposal;
      if (changeSetId != null &&
          changeSetId.isNotEmpty &&
          changeSetId != 'null') {
        proposal = await _fetchProposal(changeSetId);
      } else if (data['changesPendingApproval'] == true ||
          changed.isNotEmpty ||
          deleted.isNotEmpty) {
        proposal = await _refreshPendingProposal();
      }
      if (proposal != null && mounted) {
        setState(() => _pendingChangeProposal = proposal);
        _proposalAppliedForCurrentResponse = false;
        await _showProposal(proposal);
        if (_proposalAppliedForCurrentResponse && mounted) {
          await _runCoderCommands(data['commands']);
        }
      } else if ((changed.isNotEmpty || deleted.isNotEmpty) && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Coder informó cambios, pero no se pudo cargar la propuesta. Los archivos no se modificaron.',
            ),
          ),
        );
      } else {
        await _runCoderCommands(data['commands']);
      }
    } on ApiRequestCancelled {
      return;
    } on ApiException catch (e) {
      if (!mounted || token.isCancelled) return;
      if (e.statusCode == 409 && e.code == 'CODER_CHANGES_PENDING') {
        try {
          final pending = await _refreshPendingProposal();
          if (pending != null) {
            setState(() => _pendingChangeProposal = pending);
            await _showProposal(pending);
            return;
          }
        } catch (_) {
          // Se conserva el mensaje original si no se pudo consultar la propuesta.
        }
      }
      if (!mounted || token.isCancelled) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${e.message}\nNo se cobra una solicitud que no terminó correctamente.',
          ),
          duration: const Duration(seconds: 5),
        ),
      );
    } catch (_) {
      if (!mounted || token.isCancelled) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${AppErrorMessages.aiUnavailable}\nNo se cobra una solicitud que no terminó correctamente.',
          ),
          duration: const Duration(seconds: 5),
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _isSending = false;

          if (identical(_generationToken, token)) {
            _generationToken = null;
          }
        });
      }

      _scrollToBottom();
    }
  }

  void _insertGitHubMention() {
    final value = _messageController.value;
    final text = value.text;
    final rawCursor = value.selection.baseOffset;
    final cursor = rawCursor < 0 || rawCursor > text.length
        ? text.length
        : rawCursor;
    final needsSpace =
        cursor > 0 &&
        !RegExp(r'\s').hasMatch(text.substring(cursor - 1, cursor));
    final insertion = needsSpace ? ' @github ' : '@github ';
    final nextText =
        text.substring(0, cursor) + insertion + text.substring(cursor);
    _messageController.value = TextEditingValue(
      text: nextText,
      selection: TextSelection.collapsed(offset: cursor + insertion.length),
    );
    _messageFocusNode.requestFocus();
  }

  Future<void> _openGitHubUrl(String rawUrl) async {
    final uri = Uri.tryParse(rawUrl);
    if (uri == null || uri.scheme != 'https' || uri.host != 'github.com') {
      return;
    }
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  Future<void> _publishChangesToGitHub() async {
    if (!_hasChanges || _githubActionBusy) return;
    final fileByPath = <String, FileItem>{
      for (final file in _files.where((file) => !file.isDirectory))
        file.path: file,
    };
    final filesPayload = <Map<String, String>>[];
    for (final changedPath in _lastChangedPaths) {
      final file = fileByPath[changedPath];
      if (file == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'No encontré $changedPath en el sandbox actualizado. Recarga los archivos e intenta otra vez.',
            ),
          ),
        );
        return;
      }
      filesPayload.add({'path': changedPath, 'content': file.content});
    }

    String initialOwner = _githubOwner ?? '';
    String initialRepo = _githubRepo ?? '';
    final lastUserMessage = _messages
        .where((message) => message.fromUser)
        .toList()
        .reversed;
    for (final message in lastUserMessage) {
      final urlMatch = RegExp(
        r'github\.com/([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+)',
        caseSensitive: false,
      ).firstMatch(message.text);
      final mentionMatch = RegExp(
        r'@github\s+([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+)',
        caseSensitive: false,
      ).firstMatch(message.text);
      final match = urlMatch ?? mentionMatch;
      if (match != null) {
        initialOwner = match.group(1) ?? initialOwner;
        initialRepo = (match.group(2) ?? initialRepo).replaceFirst(
          RegExp(r'\.git$', caseSensitive: false),
          '',
        );
        break;
      }
    }

    final ownerController = TextEditingController(text: initialOwner);
    final repoController = TextEditingController(text: initialRepo);
    final branchController = TextEditingController(
      text: _githubBaseBranch ?? 'main',
    );
    final target = await showDialog<Map<String, String>>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Publicar en GitHub'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Numination creará una rama nueva y un commit remoto. No modificará la rama base ni hará merge automáticamente.',
              ),
              const SizedBox(height: 14),
              TextField(
                controller: ownerController,
                decoration: const InputDecoration(
                  labelText: 'Propietario / usuario',
                ),
              ),
              TextField(
                controller: repoController,
                decoration: const InputDecoration(labelText: 'Repositorio'),
              ),
              TextField(
                controller: branchController,
                decoration: const InputDecoration(labelText: 'Rama base'),
                textCapitalization: TextCapitalization.none,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () {
              Navigator.pop(dialogContext, {
                'owner': ownerController.text.trim(),
                'repo': repoController.text.trim().replaceFirst(
                  RegExp(r'\.git$', caseSensitive: false),
                  '',
                ),
                'baseBranch': branchController.text.trim(),
              });
            },
            child: const Text('Revisar cambios'),
          ),
        ],
      ),
    );
    ownerController.dispose();
    repoController.dispose();
    branchController.dispose();
    if (!mounted || target == null) return;
    final owner = target['owner'] ?? '';
    final repo = target['repo'] ?? '';
    final baseBranch = target['baseBranch'] ?? '';
    if (owner.isEmpty ||
        repo.isEmpty ||
        baseBranch.isEmpty ||
        filesPayload.isEmpty && _lastDeletedPaths.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Completa el repositorio, la rama y asegúrate de tener cambios.',
          ),
        ),
      );
      return;
    }

    final previewLines = <String>[
      ...filesPayload.map((file) => '+ ${file['path']}'),
      ..._lastDeletedPaths.map((path) => '− $path'),
    ];
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Confirmar publicación'),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Repositorio: $owner/$repo'),
                Text('Base: $baseBranch'),
                const SizedBox(height: 8),
                const Text('Archivos que se incluirán en la rama nueva:'),
                const SizedBox(height: 6),
                SelectableText(previewLines.join('\n')),
                const SizedBox(height: 10),
                const Text(
                  'Revisa la rama y el diff en GitHub antes de abrir una pull request.',
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Volver'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Crear rama y commit'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;

    setState(() => _githubActionBusy = true);
    try {
      final response = await ApiClient.post('/integrations/github/publish', {
        'owner': owner,
        'repo': repo,
        'baseBranch': baseBranch,
        'message': 'Numination: ${widget.projectName} — cambios revisados',
        'files': filesPayload,
        'deleted': List<String>.from(_lastDeletedPaths),
        'confirmed': true,
      });
      final data = ApiClient.decode(response) as Map<String, dynamic>;
      final branch = data['branch']?.toString() ?? '';
      final branchUrl = data['branchUrl']?.toString() ?? '';
      if (branch.isEmpty || branchUrl.isEmpty) {
        throw StateError('GitHub no devolvió el enlace de la rama.');
      }
      setState(() {
        _githubOwner = owner;
        _githubRepo = repo;
        _githubBaseBranch = baseBranch;
        _publishedBranch = branch;
        _lastChangedPaths.clear();
        _lastDeletedPaths.clear();
        _diffOriginalContent.clear();
        _hasChanges = false;
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Rama publicada: $branch'),
          action: SnackBarAction(
            label: 'Abrir rama',
            onPressed: () => _openGitHubUrl(branchUrl),
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('No se pudo publicar: $error')));
    } finally {
      if (mounted) setState(() => _githubActionBusy = false);
    }
  }

  Future<void> _runGitHubWorkflow() async {
    final owner = _githubOwner;
    final repo = _githubRepo;
    final branch = _publishedBranch;
    if (owner == null || repo == null || branch == null || _githubActionBusy) {
      return;
    }

    setState(() => _githubActionBusy = true);
    try {
      final query = Uri(queryParameters: {'owner': owner, 'repo': repo}).query;
      final response = await ApiClient.get(
        '/integrations/github/workflows?$query',
      );
      final data = ApiClient.decode(response) as Map<String, dynamic>;
      final workflows = (data['workflows'] as List? ?? const [])
          .whereType<Map>()
          .map((workflow) => Map<String, dynamic>.from(workflow))
          .where((workflow) => workflow['state']?.toString() == 'active')
          .toList();
      if (!mounted) return;
      if (workflows.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'No hay workflows activos en este repositorio. Para ejecutar pruebas, debe existir uno habilitado con workflow_dispatch.',
            ),
          ),
        );
        return;
      }

      final selected = await showAdaptiveBottomSheet<Map<String, dynamic>>(
        context: context,
        showDragHandle: true,
        builder: (sheetContext) => SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: [
              const ListTile(title: Text('Selecciona el workflow de pruebas')),
              for (final workflow in workflows)
                ListTile(
                  leading: const Icon(LucideIcons.playCircle),
                  title: Text(workflow['name']?.toString() ?? 'Workflow'),
                  subtitle: Text(workflow['path']?.toString() ?? ''),
                  onTap: () => Navigator.pop(sheetContext, workflow),
                ),
            ],
          ),
        ),
      );
      if (!mounted || selected == null) return;

      final workflowId =
          selected['id']?.toString() ??
          selected['path']?.toString().split('/').last ??
          '';
      final dispatchResponse =
          await ApiClient.post('/integrations/github/workflows/dispatch', {
            'owner': owner,
            'repo': repo,
            'workflowId': workflowId,
            'ref': branch,
            'inputs': <String, String>{},
            'confirmed': true,
          });
      final dispatchData =
          ApiClient.decode(dispatchResponse) as Map<String, dynamic>;
      final actionsUrl =
          dispatchData['actionsUrl']?.toString() ??
          'https://github.com/$owner/$repo/actions';
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'GitHub aceptó la ejecución de ${selected['name'] ?? 'las pruebas'}. El resultado todavía está pendiente.',
          ),
          action: SnackBarAction(
            label: 'Ver Actions',
            onPressed: () => _openGitHubUrl(actionsUrl),
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudieron iniciar las pruebas: $error')),
      );
    } finally {
      if (mounted) setState(() => _githubActionBusy = false);
    }
  }

  Future<void> _checkGitHubRuns() async {
    final owner = _githubOwner;
    final repo = _githubRepo;
    if (owner == null || repo == null || _githubActionBusy) return;
    setState(() => _githubActionBusy = true);
    try {
      final parameters = <String, String>{'owner': owner, 'repo': repo};
      if (_publishedBranch != null) parameters['branch'] = _publishedBranch!;
      final query = Uri(queryParameters: parameters).query;
      final response = await ApiClient.get(
        '/integrations/github/workflows/runs?$query',
      );
      final data = ApiClient.decode(response) as Map<String, dynamic>;
      final runs = (data['runs'] as List? ?? const [])
          .whereType<Map>()
          .map((run) => Map<String, dynamic>.from(run))
          .toList();
      if (!mounted) return;
      if (runs.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Todavía no hay ejecuciones registradas para esta rama.',
            ),
          ),
        );
        return;
      }
      await showAdaptiveBottomSheet<void>(
        context: context,
        showDragHandle: true,
        builder: (sheetContext) => SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: [
              const ListTile(title: Text('Ejecuciones recientes')),
              for (final run in runs)
                ListTile(
                  leading: Icon(
                    run['conclusion'] == 'success'
                        ? LucideIcons.checkCircle2
                        : run['conclusion'] == 'failure'
                        ? LucideIcons.xCircle
                        : LucideIcons.activity,
                  ),
                  title: Text(run['name']?.toString() ?? 'Workflow'),
                  subtitle: Text(
                    '${run['status'] ?? 'desconocido'}${run['conclusion'] == null ? '' : ' · ${run['conclusion']}'} · ${run['branch'] ?? ''}',
                  ),
                  trailing: const Icon(LucideIcons.externalLink),
                  onTap: () {
                    final url = run['url']?.toString() ?? '';
                    Navigator.pop(sheetContext);
                    _openGitHubUrl(url);
                  },
                ),
            ],
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('No se pudieron consultar los resultados: $error'),
        ),
      );
    } finally {
      if (mounted) setState(() => _githubActionBusy = false);
    }
  }

  Future<void> _openChangesDiff() async {
    try {
      final proposal =
          _pendingChangeProposal ?? await _refreshPendingProposal();
      if (proposal == null) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('No hay una propuesta pendiente para revisar.'),
            ),
          );
        }
        return;
      }
      if (mounted) setState(() => _pendingChangeProposal = proposal);
      await _showProposal(proposal);
    } on ApiException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'No se pudieron cargar las diferencias: ${error.message}',
            ),
          ),
        );
      }
    }
  }

  Future<void> _undoChanges() async {
    try {
      final response = await ApiClient.post(
        '/projects/${Uri.encodeComponent(widget.projectId)}/undo',
        {},
      );

      ApiClient.decode(response);

      if (!mounted) return;

      ref.read(coderPreviewProvider(widget.projectId).notifier).clear();

      setState(() {
        _hasChanges = false;
        _lastChangedPaths.clear();
        _lastDeletedPaths.clear();
        _diffOriginalContent.clear();
        _publishedBranch = null;
      });

      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Cambios revertidos')));

      await _loadFiles();
    } on ApiException catch (e) {
      if (!mounted) return;

      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(e.message)));
    } catch (_) {
      if (!mounted) return;

      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(AppErrorMessages.undoFailed)));
    }
  }

  Future<void> _downloadProject() async {
    try {
      final response = await ApiClient.get(
        '/projects/${Uri.encodeComponent(widget.projectId)}/download',
      );

      if (response.statusCode < 200 || response.statusCode >= 300) {
        ApiClient.decode(response);
        return;
      }

      final directory = await getApplicationDocumentsDirectory();

      final safeName = widget.projectName.replaceAll(
        RegExp(r'[^A-Za-z0-9._-]'),
        '-',
      );

      final file = File('${directory.path}/$safeName.zip');

      await file.writeAsBytes(response.bodyBytes, flush: true);

      if (!mounted) return;

      setState(() => _savedZipPath = file.path);

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Se guardo el proyecto en ${file.path}'),
          duration: const Duration(seconds: 6),
        ),
      );
    } on ApiException catch (e) {
      if (!mounted) return;

      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(e.message)));
    } catch (_) {
      if (!mounted) return;

      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(AppErrorMessages.downloadFailed)));
    }
  }

  void _previewFile(FileItem file) {
    if (Platform.isWindows ||
        Platform.isLinux ||
        Platform.isMacOS ||
        MediaQuery.sizeOf(context).width >= 1100) {
      if (file.isDirectory) return;
      setState(() {
        if (!_desktopOpenFiles.any((item) => item.id == file.id)) {
          _desktopOpenFiles.add(file);
        }
        _desktopSelectedFile = file;
        _desktopCodeMode = true;
      });
      return;
    }
    unawaited(_openCodeEditor(file));
  }

  void _activateDesktopCode() {
    setState(() {
      _desktopCodeMode = true;
      final changedFiles = _files
          .where(
            (file) => !file.isDirectory && _lastChangedPaths.contains(file.path),
          )
          .toList(growable: false);
      if (changedFiles.isNotEmpty) {
        for (final file in changedFiles) {
          if (!_desktopOpenFiles.any((item) => item.path == file.path)) {
            _desktopOpenFiles.add(file);
          }
        }
        _desktopSelectedFile = changedFiles.first;
      } else {
        if (_desktopSelectedFile == null) {
          for (final file in _files) {
            if (!file.isDirectory) {
              _desktopSelectedFile = file;
              break;
            }
          }
        }
        final selected = _desktopSelectedFile;
        if (selected != null &&
            !_desktopOpenFiles.any((item) => item.path == selected.path)) {
          _desktopOpenFiles.add(selected);
        }
      }
    });
  }


  void _closeDesktopFile(FileItem file) {
    setState(() {
      _desktopOpenFiles.removeWhere((item) => item.id == file.id);
      if (_desktopSelectedFile?.id == file.id) {
        _desktopSelectedFile = _desktopOpenFiles.isEmpty
            ? null
            : _desktopOpenFiles.last;
      }
    });
  }

  void _closeFileDrawerIfOpen() {
    if (_scaffoldKey.currentState?.isDrawerOpen ?? false) {
      Navigator.of(context).pop();
    }
  }

  void _selectMobileFile(FileItem file) {
    if (file.isDirectory) return;
    _closeFileDrawerIfOpen();
    setState(() {
      _mobileSelectedFile = file;
      _mobileCoderTab = _hasCompletedCoderTurn ? 1 : 0;
    });
  }

  void _updateDesktopFile(FileItem editedFile) {
    final previousFiles = _files
        .where((item) => item.path == editedFile.path && !item.isDirectory)
        .toList(growable: false);
    _diffOriginalContent.putIfAbsent(
      editedFile.path,
      () => previousFiles.isEmpty ? null : previousFiles.first.content,
    );
    setState(() {
      final index = _files.indexWhere((item) => item.id == editedFile.id);
      if (index >= 0) {
        _files[index] = editedFile;
      } else {
        _files.add(editedFile);
      }
      _lastDeletedPaths.remove(editedFile.path);
      if (!_lastChangedPaths.contains(editedFile.path)) {
        _lastChangedPaths.add(editedFile.path);
      }
      _hasChanges = true;
      _publishedBranch = null;
      _desktopSelectedFile = editedFile;
      final openIndex = _desktopOpenFiles.indexWhere((item) => item.id == editedFile.id);
      if (openIndex >= 0) _desktopOpenFiles[openIndex] = editedFile;
    });
  }

  Future<void> _openCodeEditor(FileItem file) async {
    if (file.isDirectory) return;
    final result = await Navigator.of(context).push<CoderEditorResult>(
      MaterialPageRoute<CoderEditorResult>(
        builder: (_) => CoderEditorScreen(
          projectId: widget.projectId,
          projectName: widget.projectName,
          file: file,
          onFileChanged: (editedFile) {
            if (!mounted) return;
            setState(() {
              final index = _files.indexWhere(
                (item) => item.id == editedFile.id,
              );
              if (index >= 0) {
                _files[index] = editedFile;
              } else {
                _files.add(editedFile);
              }
              if (editedFile.content != file.content) {
                _diffOriginalContent.putIfAbsent(
                  editedFile.path,
                  () => file.content,
                );
                _lastDeletedPaths.remove(editedFile.path);
                if (!_lastChangedPaths.contains(editedFile.path)) {
                  _lastChangedPaths.add(editedFile.path);
                }
                _hasChanges = true;
                _publishedBranch = null;
              } else {
                _diffOriginalContent.remove(editedFile.path);
                _lastChangedPaths.remove(editedFile.path);
                _hasChanges =
                    _lastChangedPaths.isNotEmpty ||
                    _lastDeletedPaths.isNotEmpty;
              }
            });
          },
        ),
      ),
    );
    if (!mounted || result == null) return;

    final editedFile = result.file;
    final contentChanged = editedFile.content != file.content;
    setState(() {
      final index = _files.indexWhere((item) => item.id == editedFile.id);
      if (index >= 0) {
        _files[index] = editedFile;
      } else {
        _files.add(editedFile);
      }
      if (contentChanged) {
        _lastDeletedPaths.remove(editedFile.path);
        if (!_lastChangedPaths.contains(editedFile.path)) {
          _lastChangedPaths.add(editedFile.path);
        }
        _hasChanges = true;
        _publishedBranch = null;
      }
    });

    if (result.requestCoderReview) {
      final prompt =
          'Revisa el archivo `${editedFile.path}` que adjunto y corrige los errores reales de sintaxis o lógica que encuentres. La versión adjunta es la fuente de verdad. Modifica únicamente este archivo, no elimines ni crees otros archivos y conserva el comportamiento que ya funciona. Aplica la corrección en el proyecto y explica brevemente los cambios.';
      setState(() {
        _pendingAttachments.removeWhere(
          (attachment) => attachment.name == editedFile.path,
        );
        _pendingAttachments.add(
          _CoderAttachment(
            name: editedFile.path,
            content: editedFile.content,
            sizeBytes: editedFile.content.length,
          ),
        );
        _messageController.text = prompt;
        _messageController.selection = TextSelection.collapsed(
          offset: prompt.length,
        );
      });
      await _sendMessage();
    }
  }

  Future<void> _feedback(_CoderMessage message, String kind) async {
    if (message.id == null || message.id!.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Este mensaje todavía no tiene un ID guardado.'),
        ),
      );

      return;
    }

    String? note;
    final controller = TextEditingController();

    if (kind == 'negative') {
      note = await showDialog<String>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('¿Qué falló en esta respuesta?'),
          content: TextField(
            controller: controller,
            minLines: 2,
            maxLines: 5,
            decoration: const InputDecoration(
              hintText: 'Describe qué salió mal...',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () =>
                  Navigator.pop(dialogContext, controller.text.trim()),
              child: const Text('Enviar'),
            ),
          ],
        ),
      );

      if (note == null) {
        controller.dispose();
        return;
      }
    }

    controller.dispose();

    try {
      await ApiClient.post('/feedback', {
        'messageId': message.id,
        'kind': kind,
        if (note != null && note.isNotEmpty) 'note': note,
      });

      if (!mounted) return;

      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Se envio tu mensaje')));
    } catch (e) {
      if (!mounted) return;

      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('No se pudo enviar: $e')));
    }
  }

  void _editMessage(_CoderMessage message) {
    setState(() {
      _messageController.text = message.text;
      _messageController.selection = TextSelection.fromPosition(
        TextPosition(offset: _messageController.text.length),
      );
    });
  }

  void _copyMessage(_CoderMessage message) {
    Clipboard.setData(ClipboardData(text: message.text));

    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text('Mensaje copiado')));
  }

  Future<void> _openPreview() async {
    if (_openingPreview) return;

    setState(() => _openingPreview = true);

    try {
      final data = await _requestPreview(waitForReady: true);
      final ready = data['previewReady'] == true;
      final rawUrl = data['previewUrl']?.toString().trim();
      final serverMessage = data['message']?.toString().trim();

      if (!ready || rawUrl == null || rawUrl.isEmpty) {
        final reason = serverMessage != null && serverMessage.isNotEmpty
            ? serverMessage
            : AppErrorMessages.previewNotReady;

        ref
            .read(coderPreviewProvider(widget.projectId).notifier)
            .setPreview(ready: false, url: null, message: reason);

        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(reason)));
        }
        return;
      }

      final url = _canonicalPreviewUrl(rawUrl);
      ref
          .read(coderPreviewProvider(widget.projectId).notifier)
          .setPreview(ready: true, url: url, message: null);

      if (!mounted) return;

      setState(() {
        _desktopPreviewRevision++;
        if (!_isDesktopCoder(context)) {
          _mobileCoderTab = 2;
        }
      });
    } catch (error) {
      if (!mounted) return;

      final userMessage = AppErrorMessages.fromException(
        error,
        fallback: AppErrorMessages.previewLoadFailed,
      );

      ref
          .read(coderPreviewProvider(widget.projectId).notifier)
          .setPreview(ready: false, url: null, message: userMessage);

      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(userMessage)));
    } finally {
      if (mounted) {
        setState(() => _openingPreview = false);
      }
    }
  }

  Future<void> _openPreviewInPane() => _openPreview();

  Widget _buildDesktopWorkspace(
    AppPalette palette,
    CoderPreviewState previewState,
  ) {
    return SafeArea(
      child: Column(
        children: [
          _buildDesktopTopBar(palette),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final showPreview = constraints.maxWidth >= 620;
                final previewWidth = (constraints.maxWidth * .27)
                    .clamp(220.0, 410.0)
                    .toDouble();
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: Column(
                        children: [
                          _buildDesktopContentBar(palette),
                          Expanded(
                            child: Row(
                              children: [
                                if (_showDesktopExplorer) ...[
                                  SizedBox(
                                    width: 204,
                                    child: _buildDesktopFilesPane(palette),
                                  ),
                                  Container(width: 1, color: palette.border),
                                ],
                                Expanded(
                                  child: Column(
                                    children: [
                                      Expanded(
                                        child: IndexedStack(
                                          index: _desktopCodeMode ? 1 : 0,
                                          children: [
                                            _buildDesktopChatPanel(palette),
                                            TickerMode(
                                              enabled: _desktopCodeMode,
                                              child: _buildDesktopCodePanel(palette),
                                            ),
                                          ],
                                        ),
                                      ),
                                      _buildDesktopComposer(palette),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (showPreview) ...[
                      Container(width: 1, color: palette.border),
                      SizedBox(
                        width: previewWidth,
                        child: Column(
                          children: [
                            SizedBox(
                              height: 48,
                              child: _buildDesktopPreviewToolbar(palette),
                            ),
                            Expanded(
                              child: _buildDesktopPreviewPanel(
                                palette,
                                previewState,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDesktopTopBar(AppPalette palette) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 880;
        final narrow = constraints.maxWidth < 560;
        return Container(
          height: 58,
          padding: EdgeInsets.symmetric(horizontal: narrow ? 5 : compact ? 8 : 16),
          decoration: BoxDecoration(
            color: palette.background,
            border: Border(bottom: BorderSide(color: palette.border)),
          ),
          child: Row(
            children: [
              if (compact)
                SizedBox(
                  width: narrow ? 34 : 40,
                  child: IconButton(
                    tooltip: 'Volver a chat',
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    onPressed: () => Navigator.of(context).maybePop(),
                    icon: const Icon(LucideIcons.arrowLeft, size: 18),
                  ),
                )
              else
                TextButton.icon(
                  onPressed: () => Navigator.of(context).maybePop(),
                  icon: const Icon(LucideIcons.arrowLeft, size: 17),
                  label: const Text('Volver a chat'),
                  style: TextButton.styleFrom(
                    foregroundColor: palette.textPrimary,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                ),
              const SizedBox(width: 7),
              Container(width: 1, height: 24, color: palette.border),
              const SizedBox(width: 8),
              PopupMenuButton<String>(
                tooltip: 'Opciones del proyecto',
                onSelected: (value) {
                  switch (value) {
                    case 'files':
                      setState(() => _showDesktopExplorer = !_showDesktopExplorer);
                      break;
                    case 'refresh':
                      unawaited(_loadFiles());
                      break;
                    case 'projects':
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const ProjectsScreen(),
                        ),
                      );
                      break;
                  }
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'files', child: Text('Mostrar u ocultar archivos')),
                  PopupMenuItem(value: 'refresh', child: Text('Actualizar archivos')),
                  PopupMenuDivider(),
                  PopupMenuItem(value: 'projects', child: Text('Ver proyectos')),
                ],
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: narrow ? 3 : 7, vertical: 8),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(LucideIcons.menu, size: 18),
                      SizedBox(width: narrow ? 5 : 9),
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: narrow ? 82 : compact ? 128 : 230,
                        ),
                        child: Text(
                          widget.projectName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: palette.textPrimary,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Icon(LucideIcons.chevronDown, size: 15, color: palette.textSecondary),
                    ],
                  ),
                ),
              ),
              const Spacer(),
              _DesktopModeSwitch(
                codeSelected: _desktopCodeMode,
                palette: palette,
                width: narrow ? 148 : compact ? 164 : 196,
                onCode: _activateDesktopCode,
                onChat: () {
              FocusManager.instance.primaryFocus?.unfocus();
              setState(() => _desktopCodeMode = false);
            },
              ),
              const Spacer(),
              Container(
                width: 8,
                height: 8,
                decoration: const BoxDecoration(
                  color: Color(0xFF35C779),
                  shape: BoxShape.circle,
                ),
              ),
              if (!compact) ...[
                const SizedBox(width: 8),
                Text(
                  'En vivo',
                  style: TextStyle(color: palette.textSecondary, fontSize: 12),
                ),
              ],
              SizedBox(width: compact ? 5 : 12),
              if (compact)
                SizedBox(
                  width: 38,
                  child: PopupMenuButton<String>(
                    tooltip: 'Más acciones',
                    padding: EdgeInsets.zero,
                    onSelected: (value) {
                      switch (value) {
                        case 'diff':
                          unawaited(_openChangesDiff());
                          break;
                        case 'undo':
                          unawaited(_undoChanges());
                          break;
                        case 'download':
                          unawaited(_downloadProject());
                          break;
                      }
                    },
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        value: 'diff',
                        enabled: _pendingChangeProposal != null || _hasChanges,
                        child: const Text('Diferencias'),
                      ),
                      PopupMenuItem(
                        value: 'undo',
                        enabled: _hasChanges,
                        child: const Text('Deshacer cambios'),
                      ),
                      const PopupMenuItem(
                        value: 'download',
                        child: Text('Descargar proyecto'),
                      ),
                    ],
                    icon: const Icon(LucideIcons.ellipsis, size: 19),
                  ),
                )
              else ...[
                IconButton(
                  tooltip: 'Diferencias',
                  visualDensity: VisualDensity.compact,
                  onPressed: _pendingChangeProposal != null || _hasChanges
                      ? _openChangesDiff
                      : null,
                  icon: const Icon(LucideIcons.gitCompareArrows, size: 18),
                ),
                IconButton(
                  tooltip: AppLocale.t('undo_changes'),
                  visualDensity: VisualDensity.compact,
                  onPressed: _hasChanges ? _undoChanges : null,
                  icon: const Icon(LucideIcons.undo2, size: 18),
                ),
                IconButton(
                  tooltip: AppLocale.t('download_project_zip'),
                  visualDensity: VisualDensity.compact,
                  onPressed: _downloadProject,
                  icon: const Icon(LucideIcons.download, size: 18),
                ),
              ],
            ],
          ),
        );
      },
    );
  }


  Widget _buildDesktopContentBar(AppPalette palette) {
    return SizedBox(
      height: 48,
      child: Row(
        children: [
          Expanded(
            child: _desktopCodeMode
                ? _buildDesktopFileTabs(palette)
                : Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: Row(
                      children: [
                        Container(
                          width: 7,
                          height: 7,
                          decoration: const BoxDecoration(
                            color: Color(0xFF35C779),
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Text(
                          'Asistente AI',
                          style: TextStyle(
                            color: palette.textPrimary,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(width: 9),
                        if (_isSending)
                          Text(
                            'Generando…',
                            style: TextStyle(
                              color: palette.textSecondary,
                              fontSize: 11,
                            ),
                          ),
                      ],
                    ),
                  ),
          ),
          if (!_desktopCodeMode)
            IconButton(
              tooltip: _showDesktopExplorer ? 'Ocultar archivos' : 'Mostrar archivos',
              visualDensity: VisualDensity.compact,
              onPressed: () => setState(
                () => _showDesktopExplorer = !_showDesktopExplorer,
              ),
              icon: Icon(
                _showDesktopExplorer
                    ? LucideIcons.folderOpen
                    : LucideIcons.folderOpen,
                size: 17,
                color: palette.textSecondary,
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildDesktopFileTabs(AppPalette palette) {
    final tabs = _desktopOpenFiles;
    return Row(
      children: [
        Expanded(
          child: tabs.isEmpty
              ? Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  child: Text(
                    'Archivos del proyecto',
                    style: TextStyle(color: palette.textSecondary, fontSize: 12),
                  ),
                )
              : ListView(
                  scrollDirection: Axis.horizontal,
                  children: tabs.map((file) {
                    final active = _desktopSelectedFile?.id == file.id;
                    final extension = file.path.split('.').last.toLowerCase();
                    final icon = switch (extension) {
                      'tsx' || 'jsx' || 'ts' || 'js' => LucideIcons.fileCode2,
                      'css' || 'scss' => LucideIcons.code2,
                      'html' => LucideIcons.code2,
                      'dart' => LucideIcons.code2,
                      'json' => LucideIcons.code2,
                      _ => LucideIcons.fileCode2,
                    };
                    return InkWell(
                      onTap: () => setState(() => _desktopSelectedFile = file),
                      child: Container(
                        constraints: const BoxConstraints(maxWidth: 210),
                        padding: const EdgeInsets.symmetric(horizontal: 13),
                        decoration: BoxDecoration(
                          color: active ? palette.surface : Colors.transparent,
                          border: Border(
                            right: BorderSide(color: palette.border),
                            bottom: BorderSide(
                              color: active ? palette.accent : Colors.transparent,
                              width: 2,
                            ),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(icon, size: 15, color: palette.textSecondary),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                file.path.split('/').last,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: active ? palette.textPrimary : palette.textSecondary,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                            const SizedBox(width: 7),
                            InkWell(
                              borderRadius: BorderRadius.circular(8),
                              onTap: () => _closeDesktopFile(file),
                              child: Padding(
                                padding: const EdgeInsets.all(3),
                                child: Icon(LucideIcons.x, size: 13, color: palette.textSecondary),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }).toList(growable: false),
                ),
        ),
        IconButton(
          tooltip: 'Archivos del proyecto',
          visualDensity: VisualDensity.compact,
          onPressed: () => setState(() => _showDesktopExplorer = !_showDesktopExplorer),
          icon: Icon(
            _showDesktopExplorer ? LucideIcons.folderOpen : LucideIcons.folderOpen,
            size: 17,
            color: palette.textSecondary,
          ),
        ),
      ],
    );
  }

  Widget _buildDesktopChatPanel(AppPalette palette) {
    return Column(
      children: [
        Expanded(
          child: _loadingMessages && _messages.isEmpty
              ? const Center(child: _CoderThinking())
              : _messages.isEmpty
              ? _buildAgentWelcome(palette)
              : ListView.builder(
                  controller: _scrollController,
                  padding: const EdgeInsets.fromLTRB(20, 22, 20, 20),
                  itemCount: _messages.length + (_isSending ? 1 : 0),
                  itemBuilder: (context, index) {
                    if (index == _messages.length) return const _CoderThinking();
                    final message = _messages[index];
                    return _CoderMessageBubble(
                      message: message,
                      palette: palette,
                      onCopy: _copyMessage,
                      onEdit: _editMessage,
                      onFeedback: _feedback,
                    );
                  },
                ),
        ),
        if (_pendingAttachments.isNotEmpty)
          SizedBox(
            height: 48,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: _pendingAttachments.map((file) => Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: InputChip(
                    avatar: const Icon(LucideIcons.fileText, size: 15),
                    label: Text(file.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                    onDeleted: () => setState(() => _pendingAttachments.remove(file)),
                  ),
                )).toList(growable: false),
              ),
            ),
          ),
        if (_overthink)
          Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(22, 0, 22, 7),
              child: Text('Sobrepensar activado', style: TextStyle(color: palette.textSecondary, fontSize: 11)),
            ),
          ),
      ],
    );
  }

  Widget _buildDesktopCodePanel(AppPalette palette) {
    final selected = _desktopSelectedFile;
    return Column(
      children: [
        Expanded(
          child: selected == null
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(LucideIcons.fileCode2, size: 32, color: palette.textSecondary),
                      const SizedBox(height: 12),
                      Text(
                        _loadingFiles ? 'Cargando archivos…' : 'Abre un archivo para comenzar',
                        style: TextStyle(color: palette.textSecondary, fontSize: 13),
                      ),
                      const SizedBox(height: 14),
                      OutlinedButton.icon(
                        onPressed: () => setState(() => _showDesktopExplorer = true),
                        icon: const Icon(LucideIcons.folderOpen, size: 17),
                        label: const Text('Explorar archivos'),
                      ),
                    ],
                  ),
                )
              : CoderEditorScreen(
                  key: ValueKey('desktop-code-${selected.id}'),
                  projectId: widget.projectId,
                  projectName: widget.projectName,
                  file: selected,
                  embedded: true,
                  minimalEmbedded: true,
                  onFileChanged: _updateDesktopFile,
                  onPreviewRequested: _openPreviewInPane,
                  onDiffRequested: _openChangesDiff,
                  onTerminalRequested: _openLocalTerminal,
                ),
        ),
        _buildDesktopCodeStatus(palette),
      ],
    );
  }

  Widget _buildDesktopCodeStatus(AppPalette palette) {
    final file = _desktopSelectedFile;
    final extension = file?.path.split('.').last.toUpperCase() ?? 'TEXT';
    final hasLocalChanges = file != null && _lastChangedPaths.contains(file.path);
    return Container(
      height: 29,
      padding: const EdgeInsets.symmetric(horizontal: 18),
      decoration: BoxDecoration(
        color: palette.background,
        border: Border(top: BorderSide(color: palette.border)),
      ),
      child: Row(
        children: [
          Text(
            'UTF-8  ·  ${extension.isEmpty ? 'TEXT' : extension}',
            style: TextStyle(color: palette.textSecondary, fontSize: 10),
          ),
          const SizedBox(width: 12),
          Text(
            hasLocalChanges ? 'Cambios detectados' : 'Listo',
            style: TextStyle(color: hasLocalChanges ? const Color(0xFFFFC857) : palette.textSecondary, fontSize: 10),
          ),
          const Spacer(),
          if (_hasChanges)
            TextButton(
              onPressed: _openChangesDiff,
              child: const Text('Revisar cambios'),
            ),
        ],
      ),
    );
  }

  Widget _buildDesktopComposer(AppPalette palette) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 7, 18, 12),
      child: Container(
        constraints: const BoxConstraints(minHeight: 48, maxHeight: 150),
        decoration: BoxDecoration(
          color: palette.surface,
          border: Border.all(color: palette.border),
          borderRadius: BorderRadius.circular(13),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            IconButton(
              tooltip: 'Adjuntar archivo',
              onPressed: _isSending ? null : _openAddMenu,
              icon: Icon(LucideIcons.plus, color: palette.textSecondary, size: 19),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: palette.surfaceAlt,
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: Focus(
                    onKeyEvent: (node, event) {
                      if (event is KeyDownEvent &&
                          event.logicalKey == LogicalKeyboardKey.enter &&
                          !HardwareKeyboard.instance.isShiftPressed) {
                        if (!_isSending) _sendMessage();
                        return KeyEventResult.handled;
                      }
                      return KeyEventResult.ignored;
                    },
                    child: TextField(
                      controller: _messageController,
                      focusNode: _messageFocusNode,
                      minLines: 1,
                      maxLines: 4,
                      textCapitalization: TextCapitalization.sentences,
                      keyboardType: TextInputType.multiline,
                      textInputAction: TextInputAction.send,
                      cursorColor: palette.accent,
                      style: TextStyle(
                        color: palette.textPrimary,
                        fontSize: 13,
                        height: 1.4,
                      ),
                      decoration: InputDecoration(
                        hintText: 'Pide un cambio o diseña con código…',
                        hintStyle: TextStyle(
                          color: palette.textSecondary,
                          fontSize: 13,
                        ),
                        filled: false,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        isCollapsed: true,
                        contentPadding: EdgeInsets.zero,
                      ),
                      onSubmitted: (_) {
                        if (!_isSending) _sendMessage();
                      },
                    ),
                  ),
                ),
              ),
            ),
            IconButton(
              tooltip: _isListening ? 'Detener dictado' : 'Dictar mensaje',
              onPressed: _isSending ? null : _toggleListening,
              icon: Icon(_isListening ? LucideIcons.micOff : LucideIcons.mic, color: palette.textSecondary, size: 18),
            ),
            Padding(
              padding: const EdgeInsets.only(right: 6, bottom: 5),
              child: IconButton.filled(
                tooltip: _isSending ? 'Detener' : 'Enviar',
                onPressed: _isSending ? _cancelGeneration : _sendMessage,
                style: IconButton.styleFrom(
                  backgroundColor: palette.textPrimary,
                  foregroundColor: palette.background,
                  minimumSize: const Size(34, 34),
                  fixedSize: const Size(34, 34),
                  padding: EdgeInsets.zero,
                  shape: const CircleBorder(),
                ),
                icon: Icon(_isSending ? LucideIcons.square : LucideIcons.arrowUp, size: 17),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDesktopPreviewToolbar(AppPalette palette) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Row(
        children: [
          Expanded(
            child: IconButton(
              tooltip: 'Actualizar preview',
              visualDensity: VisualDensity.compact,
              onPressed: _openingPreview ? null : _openPreviewInPane,
              icon: _openingPreview
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(LucideIcons.refreshCw, size: 17),
            ),
          ),
          IconButton(
            tooltip: _previewAsMobile ? 'Vista de escritorio' : 'Vista móvil',
            visualDensity: VisualDensity.compact,
            onPressed: () => setState(() => _previewAsMobile = !_previewAsMobile),
            icon: Icon(_previewAsMobile ? LucideIcons.monitor : LucideIcons.smartphone, size: 17),
          ),
          PopupMenuButton<double>(
            tooltip: 'Zoom de preview',
            initialValue: _previewZoom,
            onSelected: (value) => setState(() => _previewZoom = value),
            itemBuilder: (_) => const [
              PopupMenuItem(value: .75, child: Text('75%')),
              PopupMenuItem(value: .9, child: Text('90%')),
              PopupMenuItem(value: 1, child: Text('100%')),
              PopupMenuItem(value: 1.1, child: Text('110%')),
            ],
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 7),
              child: Text('${(_previewZoom * 100).round()}%', style: TextStyle(color: palette.textSecondary, fontSize: 11)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDesktopPreviewPanel(
    AppPalette palette,
    CoderPreviewState previewState,
  ) {
    final ready = previewState.ready && (previewState.url?.isNotEmpty ?? false);
    return ColoredBox(
      color: const Color(0xFF101010),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (ready)
            LayoutBuilder(
              builder: (context, constraints) {
                final previewWidth = _previewAsMobile
                    ? 390.0
                    : constraints.maxWidth;
                return Center(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    width: previewWidth.clamp(1.0, constraints.maxWidth),
                    height: constraints.maxHeight,
                    child: Transform.scale(
                      scale: _previewZoom,
                      alignment: Alignment.topCenter,
                      child: _CoderPreviewSurface(
                        key: ValueKey('${previewState.url}-$_desktopPreviewRevision'),
                        previewUrl: previewState.url!,
                        projectName: widget.projectName,
                        embedded: true,
                      ),
                    ),
                  ),
                );
              },
            )
          else
            CustomPaint(
              painter: const _CoderCheckerboardPainter(),
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(22),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(LucideIcons.appWindow, size: 28, color: Colors.white.withValues(alpha: .38)),
                      const SizedBox(height: 13),
                      const Text(
                        'Aquí aparecerá tu aplicación',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Color(0xFF858585), fontSize: 14, height: 1.45),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        _openingPreview ? 'Preparando vista previa…' : (previewState.message ?? 'La preview se mostrará cuando esté lista.'),
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Color(0xFF666666), fontSize: 11, height: 1.4),
                      ),
                      const SizedBox(height: 14),
                      if (!_openingPreview)
                        TextButton.icon(
                          onPressed: _openPreviewInPane,
                          icon: const Icon(LucideIcons.play, size: 15),
                          label: const Text('Abrir preview'),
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

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) return;

      _scrollController.animateTo(
        _scrollController.position.maxScrollExtent,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
    });
  }

  List<Widget> _buildFileTree({String parentPath = '', int depth = 0}) {
    final widgets = <Widget>[];
    final normalizedParent = parentPath
        .replaceAll('\\', '/')
        .replaceAll(RegExp(r'/+'), '/')
        .replaceAll(RegExp(r'^/+|/+$'), '');
    final prefix = normalizedParent.isEmpty ? '' : '$normalizedParent/';
    final folderNames = <String>{};
    final directFiles = <FileItem>[];

    for (final file in _files) {
      final path = file.path
          .replaceAll('\\', '/')
          .replaceAll(RegExp(r'/+'), '/')
          .replaceAll(RegExp(r'^/+|/+$'), '');
      if (path.isEmpty || !path.startsWith(prefix)) continue;
      final remainder = path.substring(prefix.length);
      if (remainder.isEmpty) continue;
      final segments = remainder.split('/');
      if (file.isDirectory || segments.length > 1) {
        folderNames.add(segments.first);
      } else {
        directFiles.add(file);
      }
    }

    final folders = folderNames.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    directFiles.sort(
      (a, b) => a.path.toLowerCase().compareTo(b.path.toLowerCase()),
    );

    for (final folderName in folders) {
      final folderPath = prefix + folderName;
      final expanded = _expandedFolders.contains(folderPath);
      widgets.add(
        Padding(
          padding: EdgeInsets.only(left: depth * 14.0),
          child: Material(
            type: MaterialType.transparency,
            child: ListTile(
              dense: true,
              visualDensity: VisualDensity.compact,
              minLeadingWidth: 18,
              horizontalTitleGap: 8,
              leading: Icon(
                expanded ? LucideIcons.folderOpen : LucideIcons.folder,
                size: 17,
              ),
              title: Text(
                folderName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12),
              ),
              trailing: Icon(
                expanded ? LucideIcons.chevronDown : LucideIcons.chevronRight,
                size: 15,
              ),
              onTap: () {
                setState(() {
                  if (expanded) {
                    _expandedFolders.remove(folderPath);
                  } else {
                    _expandedFolders.add(folderPath);
                  }
                });
              },
            ),
          ),
        ),
      );
      if (expanded) {
        widgets.addAll(
          _buildFileTree(parentPath: folderPath, depth: depth + 1),
        );
      }
    }

    for (final file in directFiles) {
      final selected =
          _desktopSelectedFile?.id == file.id ||
          _mobileSelectedFile?.id == file.id;
      final normalizedPath = file.path.replaceAll('\\', '/');
      final name = normalizedPath.split('/').last;
      widgets.add(
        Padding(
          padding: EdgeInsets.only(left: depth * 14.0),
          child: Material(
            type: MaterialType.transparency,
            child: ListTile(
              dense: true,
              visualDensity: VisualDensity.compact,
              minLeadingWidth: 18,
              horizontalTitleGap: 8,
              selected: selected,
              leading: const Icon(LucideIcons.fileCode2, size: 16),
              title: Tooltip(
                message: file.path,
                child: Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12),
                ),
              ),
              onTap: () {
                _closeFileDrawerIfOpen();
                _previewFile(file);
              },
            ),
          ),
        ),
      );
    }

    if (widgets.isEmpty && parentPath.isEmpty) {
      widgets.add(
        const Padding(
          padding: EdgeInsets.all(16),
          child: Text('Este proyecto aún no tiene archivos.'),
        ),
      );
    }
    return widgets;
  }

  Widget _buildDesktopFilesPane(AppPalette palette) {
    return Material(
      color: palette.surface,
      child: Container(
        decoration: BoxDecoration(
          color: palette.surface,
          border: Border.all(color: palette.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: 46,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  children: [
                    Icon(
                      LucideIcons.folderOpen,
                      size: 15,
                      color: palette.accent,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'FILES',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: palette.textSecondary,
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.0,
                        ),
                      ),
                    ),
                    Text(
                      '${_files.length}',
                      style: TextStyle(
                        color: palette.textSecondary,
                        fontSize: 11,
                      ),
                    ),
                    const SizedBox(width: 4),
                    IconButton(
                      tooltip: 'Actualizar archivos',
                      visualDensity: VisualDensity.compact,
                      onPressed: _loadingFiles ? null : _loadFiles,
                      icon: const Icon(LucideIcons.refreshCw, size: 14),
                    ),
                  ],
                ),
              ),
            ),
            Divider(height: 1, color: palette.border),
            Expanded(
              child: _loadingFiles
                  ? const Center(
                      child: NumiSkeleton(
                        kind: NumiSkeletonKind.files,
                        dense: true,
                      ),
                    )
                  : ListView(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      children: _buildFileTree(),
                    ),
            ),
          ],
        ),
      ),
    );
  }


  Widget _buildDesktopToolbar(AppPalette palette) {
    final projectPath = _localDirectoryPath?.trim().isNotEmpty == true
        ? '${widget.projectName} ($_localDirectoryPath)'
        : widget.projectName;

    return Container(
      height: 58,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        color: palette.surface,
        border: Border(bottom: BorderSide(color: palette.border)),
      ),
      child: Row(
        children: [
          IconButton(
            tooltip: _showDesktopExplorer ? 'Ocultar Files' : 'Mostrar Files',
            onPressed: () =>
                setState(() => _showDesktopExplorer = !_showDesktopExplorer),
            visualDensity: VisualDensity.compact,
            icon: Icon(LucideIcons.menu, color: palette.textPrimary),
          ),
          Container(
            width: 29,
            height: 29,
            decoration: BoxDecoration(
              color: palette.accent.withValues(alpha: .11),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(LucideIcons.code2, color: palette.accent, size: 17),
          ),
          const SizedBox(width: 8),
          Text(
            'Numination',
            maxLines: 1,
            style: TextStyle(
              color: palette.textPrimary,
              fontSize: 15,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(width: 14),
          Container(width: 1, height: 24, color: palette.border),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'Project: $projectPath',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: palette.textPrimary, fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _openLocalTerminal() async {
    final rawPath = _localDirectoryPath?.trim();
    if (rawPath == null || rawPath.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Vincula una carpeta local para abrir la terminal del proyecto.',
          ),
        ),
      );
      return;
    }
    final directory = Directory(rawPath);
    if (!await directory.exists()) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('La carpeta local del proyecto ya no existe.'),
          ),
        );
      }
      return;
    }
    try {
      if (Platform.isWindows) {
        await Process.start(
          Platform.environment['ComSpec'] ?? 'cmd.exe',
          const ['/K'],
          workingDirectory: directory.path,
          mode: ProcessStartMode.detached,
          runInShell: false,
        );
        return;
      }
      if (Platform.isMacOS) {
        await Process.start('open', [
          '-a',
          'Terminal',
          directory.path,
        ], mode: ProcessStartMode.detached);
        return;
      }
      const terminals = <String>[
        'x-terminal-emulator',
        'kgx',
        'kitty',
        'foot',
        'alacritty',
        'konsole',
        'gnome-terminal',
        'xterm',
      ];
      for (final executable in terminals) {
        try {
          await Process.start(
            executable,
            const <String>[],
            workingDirectory: directory.path,
            mode: ProcessStartMode.detached,
            runInShell: false,
          );
          return;
        } catch (_) {
          // Try the next installed terminal emulator; no shell command is executed here.
        }
      }
      throw StateError('No se encontró un emulador de terminal compatible.');
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudo abrir la terminal local: $error')),
      );
    }
  }

  Widget _buildMobileCodeWorkspace(AppPalette palette) {
    final selectedFile = _mobileSelectedFile;
    return Column(
      children: [
        Container(
          height: 52,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: palette.surface,
            border: Border(bottom: BorderSide(color: palette.border)),
          ),
          child: Row(
            children: [
              if (selectedFile != null)
                IconButton(
                  tooltip: 'Volver a los archivos',
                  onPressed: () => setState(() => _mobileSelectedFile = null),
                  icon: const Icon(LucideIcons.arrowLeft, size: 19),
                ),
              Icon(
                selectedFile == null
                    ? LucideIcons.folder
                    : LucideIcons.fileCode2,
                size: 18,
                color: palette.accent,
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  selectedFile?.path ?? 'Archivos del proyecto',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: palette.textPrimary,
                    fontWeight: FontWeight.w600,
                    fontSize: 14,
                  ),
                ),
              ),
              if (selectedFile == null)
                Text(
                  '${_files.where((file) => !file.isDirectory).length}',
                  style: TextStyle(color: palette.textSecondary, fontSize: 12),
                ),
            ],
          ),
        ),
        Expanded(
          child: selectedFile != null
              ? CoderEditorScreen(
                  key: ValueKey('mobile-${selectedFile.id}'),
                  projectId: widget.projectId,
                  projectName: widget.projectName,
                  file: selectedFile,
                  embedded: true,
                  onFileChanged: _updateDesktopFile,
                )
              : _loadingFiles
              ? const Center(child: NumiSkeleton(kind: NumiSkeletonKind.files))
              : _files.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      _errorText ?? 'Este proyecto aún no tiene archivos.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: palette.textSecondary),
                    ),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  itemCount: _files.length,
                  separatorBuilder: (_, _) =>
                      Divider(height: 1, indent: 58, color: palette.border),
                  itemBuilder: (context, index) {
                    final file = _files[index];
                    return ListTile(
                      minVerticalPadding: 8,
                      leading: Icon(
                        file.isDirectory
                            ? LucideIcons.folder
                            : LucideIcons.fileCode2,
                        color: palette.textSecondary,
                      ),
                      title: Text(
                        file.path,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: palette.textPrimary),
                      ),
                      trailing: file.isDirectory
                          ? const Icon(LucideIcons.chevronRight, size: 18)
                          : null,
                      onTap: () => _selectMobileFile(file),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildMobilePreviewWorkspace(CoderPreviewState previewState) {
    final url = previewState.url;
    if (previewState.ready && url != null && url.isNotEmpty) {
      return _CoderPreviewSurface(
        key: ValueKey('$url-$_desktopPreviewRevision'),
        previewUrl: url,
        projectName: widget.projectName,
        embedded: true,
      );
    }

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: __CoderPreviewCard(
            ready: previewState.ready,
            openingPreview: _openingPreview,
            message: previewState.message,
            onOpen: _openPreview,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final desktop =
        Platform.isWindows ||
        Platform.isLinux ||
        Platform.isMacOS ||
        MediaQuery.sizeOf(context).width >= 1100;
    final userPalette = ref.watch(appPaletteProvider);
    final palette = desktop ? AppPalette.of(AppThemeMode.dark) : userPalette;
    final previewState = ref.watch(coderPreviewProvider(widget.projectId));
    if (desktop) {
      return Theme(
        data: buildTheme(palette),
        child: Scaffold(
          key: _scaffoldKey,
          backgroundColor: palette.background,
          body: _buildDesktopWorkspace(palette, previewState),
        ),
      );
    }
    final accountEmail = Supabase.instance.client.auth.currentUser?.email ?? '';
    final workHome = _messages.isEmpty && !_loadingMessages;
    final mobileWorkHome = workHome && !desktop;

    final mobileDestinationTabs = <int>[
      0,
      if (_hasCompletedCoderTurn) 1,
      if (_hasCompletedCoderTurn) 2,
    ];
    final mobileDestinations = <NavigationDestination>[
      const NavigationDestination(
        icon: Icon(LucideIcons.messagesSquare),
        label: 'Chat',
      ),
      if (_hasCompletedCoderTurn)
        const NavigationDestination(
          icon: Icon(LucideIcons.code2),
          label: 'Editor',
        ),
      if (_hasCompletedCoderTurn)
        const NavigationDestination(
          icon: Icon(LucideIcons.eye),
          label: 'Preview',
        ),
    ];
    final selectedMobileDestinationIndex = mobileDestinationTabs.indexOf(
      _mobileCoderTab,
    );

    return Theme(
      data: buildTheme(palette),
      child: Scaffold(
        key: _scaffoldKey,
        backgroundColor: palette.background,
        drawer: desktop
            ? null
            : Drawer(
                backgroundColor: palette.surface,
                child: SafeArea(
                  child: Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
                        child: Container(
                          padding: const EdgeInsets.all(13),
                          decoration: BoxDecoration(
                            color: palette.surfaceAlt,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: palette.border),
                          ),
                          child: Row(
                            children: [
                              Container(
                                width: 40,
                                height: 40,
                                decoration: BoxDecoration(
                                  color: palette.accent.withValues(alpha: 0.13),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Icon(
                                  LucideIcons.code2,
                                  color: palette.accent,
                                ),
                              ),
                              const SizedBox(width: 11),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Files',
                                      style: TextStyle(
                                        color: palette.textSecondary,
                                        fontSize: 9,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: 1.0,
                                      ),
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      widget.projectName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: palette.textPrimary,
                                        fontSize: 14,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 18,
                          vertical: 5,
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                'Files',
                                style: TextStyle(
                                  color: palette.textSecondary,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 1.0,
                                ),
                              ),
                            ),
                            Text(
                              '${_files.length}',
                              style: TextStyle(
                                color: palette.textSecondary,
                                fontSize: 11,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Expanded(
                        child: ListView(
                          padding: const EdgeInsets.fromLTRB(10, 4, 10, 12),
                          children: _buildFileTree(),
                        ),
                      ),
                      Divider(color: palette.border, height: 1),
                      ListTile(
                        leading: Icon(
                          LucideIcons.arrowLeft,
                          color: palette.textSecondary,
                          size: 19,
                        ),
                        title: Text(
                          AppLocale.t('back_to_chats'),
                          style: TextStyle(
                            color: palette.textPrimary,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        onTap: () {
                          Navigator.pop(context);
                          Navigator.of(context).maybePop();
                        },
                      ),
                      Divider(color: palette.border, height: 1),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(10, 8, 4, 8),
                        child: Row(
                          children: [
                            Expanded(
                              child: InkWell(
                                borderRadius: BorderRadius.circular(12),
                                onTap: () {
                                  Navigator.pop(context);
                                  Navigator.of(context).push(
                                    MaterialPageRoute<void>(
                                      builder: (_) =>
                                          const CustomStringsScreen(),
                                    ),
                                  );
                                },
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 5,
                                  ),
                                  child: Row(
                                    children: [
                                      CircleAvatar(
                                        radius: 18,
                                        backgroundColor: palette.surfaceAlt,
                                        child: _drawerAvatarUrl == null
                                            ? Icon(
                                                LucideIcons.userRound,
                                                size: 17,
                                                color: palette.textSecondary,
                                              )
                                            : ClipOval(
                                                child: Image.network(
                                                  _drawerAvatarUrl!,
                                                  width: 36,
                                                  height: 36,
                                                  fit: BoxFit.cover,
                                                  errorBuilder: (_, _, _) => Icon(
                                                    LucideIcons.userRound,
                                                    size: 17,
                                                    color: palette.textSecondary,
                                                  ),
                                                ),
                                              ),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              _drawerAccountName ?? 'Tu cuenta',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                color: palette.textPrimary,
                                                fontSize: 12,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                            if (accountEmail.isNotEmpty)
                                              Text(
                                                accountEmail,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  color: palette.textSecondary,
                                                  fontSize: 10,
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
                            IconButton(
                              tooltip: 'Ajustes',
                              onPressed: () {
                                Navigator.pop(context);
                                Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                    builder: (_) => const SettingsScreen(),
                                  ),
                                );
                              },
                              icon: Icon(
                                LucideIcons.settings2,
                                color: palette.textSecondary,
                                size: 18,
                              ),
                            ),
                            IconButton(
                              tooltip: 'Cerrar sesión',
                              onPressed: () => ref
                                  .read(authControllerProvider.notifier)
                                  .signOut(),
                              icon: Icon(
                                LucideIcons.logOut,
                                color: palette.textSecondary,
                                size: 18,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
        appBar: desktop
            ? null
            : AppBar(
                automaticallyImplyLeading: false,
                toolbarHeight: desktop ? 50 : kToolbarHeight,
                elevation: 0,
                scrolledUnderElevation: 0,
                surfaceTintColor: Colors.transparent,
                titleSpacing: desktop ? 16 : null,
                bottom: desktop
                    ? PreferredSize(
                        preferredSize: const Size.fromHeight(1),
                        child: Divider(height: 1, color: palette.border),
                      )
                    : null,
                backgroundColor: palette.background,
                centerTitle: mobileWorkHome,
                leading: desktop
                    ? null
                    : IconButton(
                        tooltip: AppLocale.t('menu'),
                        onPressed: () =>
                            _scaffoldKey.currentState?.openDrawer(),
                        icon: const Icon(LucideIcons.menu),
                      ),
                title: desktop
                    ? Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            LucideIcons.code2,
                            size: 17,
                            color: palette.textSecondary,
                          ),
                          const SizedBox(width: 9),
                          Text(
                            'Numination Coder · Sandbox',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: palette.textPrimary,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      )
                    : mobileWorkHome
                    ? Container(
                        height: 38,
                        padding: const EdgeInsets.all(3),
                        decoration: BoxDecoration(
                          color: palette.surfaceAlt,
                          borderRadius: BorderRadius.circular(24),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SizedBox(
                              width: 104,
                              child: TextButton(
                                onPressed: () =>
                                    Navigator.of(context).maybePop(),
                                child: Text(
                                  'Chat',
                                  style: TextStyle(
                                    color: palette.textSecondary,
                                    fontSize: 12,
                                  ),
                                ),
                              ),
                            ),
                            Container(
                              width: 104,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: palette.surface,
                                borderRadius: BorderRadius.circular(22),
                              ),
                              child: Text(
                                'Coder',
                                style: TextStyle(
                                  color: palette.textPrimary,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.projectName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 16),
                          ),
                          Text(
                            '${_coderProviderLabel(_coderProvider)} · Sandbox${_localDirectoryPath == null ? '' : ' · Local'}',
                            style: const TextStyle(fontSize: 11),
                          ),
                        ],
                      ),
                actions: mobileWorkHome
                    ? [
                        TextButton.icon(
                          onPressed: () => Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => const PlansScreen(),
                            ),
                          ),
                          icon: const Icon(LucideIcons.sparkles, size: 17),
                          label: const Text('Gratis'),
                        ),
                      ]
                    : [
                        IconButton(
                          tooltip: 'Diferencias',
                          onPressed: _pendingChangeProposal != null
                              ? _openChangesDiff
                              : null,
                          icon: const Icon(LucideIcons.gitCompareArrows),
                        ),
                        IconButton(
                          tooltip: AppLocale.t('undo_changes'),
                          onPressed: _hasChanges ? _undoChanges : null,
                          icon: const Icon(LucideIcons.undo2),
                        ),
                        IconButton(
                          tooltip: _showFiles
                              ? AppLocale.t('hide_files')
                              : AppLocale.t('show_files'),
                          onPressed: () => setState(() {
                            if (desktop) {
                              _showDesktopExplorer = !_showDesktopExplorer;
                            } else {
                              _mobileCoderTab = 1;
                              _showFiles = false;
                            }
                          }),
                          icon: Icon(
                            (desktop ? _showDesktopExplorer : _showFiles)
                                ? LucideIcons.folderOpen
                                : LucideIcons.folder,
                          ),
                        ),
                        IconButton(
                          tooltip: AppLocale.t('download_project_zip'),
                          onPressed: _downloadProject,
                          icon: const Icon(LucideIcons.download),
                        ),
                      ],
              ),
        body: SafeArea(
          child: Column(
            children: [
              if (desktop) _buildDesktopToolbar(palette),
              Expanded(
                child: !desktop && _mobileCoderTab == 1
                    ? _buildMobileCodeWorkspace(palette)
                    : !desktop && _mobileCoderTab == 2
                    ? _buildMobilePreviewWorkspace(previewState)
                    : mobileWorkHome
                    ? _buildWorkHome(palette)
                    : Row(
                        children: [
                          if (desktop && _showDesktopExplorer)
                            SizedBox(
                              width: 230,
                              child: _buildDesktopFilesPane(palette),
                            ),
                          if (desktop && _showDesktopExplorer)
                            const SizedBox(width: 8),
                          Expanded(
                            flex: 5,
                            child: Container(
                              clipBehavior: desktop
                                  ? Clip.antiAlias
                                  : Clip.none,
                              decoration: desktop
                                  ? BoxDecoration(
                                      color: palette.surface,
                                      border: Border.all(color: palette.border),
                                      borderRadius: BorderRadius.circular(8),
                                    )
                                  : null,
                              child: Column(
                                children: [
                                  if (_showFiles && !desktop)
                                    Container(
                                      height: 196,
                                      decoration: BoxDecoration(
                                        color: palette.surface,
                                        border: Border(
                                          bottom: BorderSide(
                                            color: palette.border,
                                          ),
                                        ),
                                      ),
                                      child: Column(
                                        children: [
                                          SizedBox(
                                            height: 38,
                                            child: Padding(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 14,
                                                  ),
                                              child: Row(
                                                children: [
                                                  Icon(
                                                    LucideIcons.folderOpen,
                                                    size: 15,
                                                    color: palette.accent,
                                                  ),
                                                  const SizedBox(width: 8),
                                                  Text(
                                                    AppLocale.t(
                                                      'project_files',
                                                    ),
                                                    style: TextStyle(
                                                      color:
                                                          palette.textSecondary,
                                                      fontSize: 10,
                                                      fontWeight:
                                                          FontWeight.w800,
                                                      letterSpacing: 0.8,
                                                    ),
                                                  ),
                                                  const Spacer(),
                                                  Text(
                                                    '${_files.length}',
                                                    style: TextStyle(
                                                      color:
                                                          palette.textSecondary,
                                                      fontSize: 11,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ),
                                          Expanded(
                                            child: _loadingFiles
                                                ? const Center(
                                                    child: NumiSkeleton(
                                                      kind: NumiSkeletonKind
                                                          .files,
                                                      dense: true,
                                                    ),
                                                  )
                                                : _files.isEmpty
                                                ? Center(
                                                    child: Text(
                                                      _errorText ??
                                                          AppLocale.t(
                                                            'project_no_files',
                                                          ),
                                                      style: TextStyle(
                                                        color: palette
                                                            .textSecondary,
                                                        fontSize: 12,
                                                      ),
                                                    ),
                                                  )
                                                : ListView.builder(
                                                    itemCount: _files.length,
                                                    itemBuilder: (context, index) {
                                                      final file =
                                                          _files[index];
                                                      return ListTile(
                                                        dense: true,
                                                        visualDensity:
                                                            VisualDensity
                                                                .compact,
                                                        leading: Icon(
                                                          file.isDirectory
                                                              ? LucideIcons
                                                                    .folder
                                                              : LucideIcons
                                                                    .fileCode2,
                                                          color: palette
                                                              .textSecondary,
                                                          size: 18,
                                                        ),
                                                        title: Text(
                                                          file.path,
                                                          maxLines: 1,
                                                          overflow: TextOverflow
                                                              .ellipsis,
                                                          style: TextStyle(
                                                            color: palette
                                                                .textPrimary,
                                                            fontSize: 12,
                                                          ),
                                                        ),
                                                        onTap: () =>
                                                            _previewFile(file),
                                                      );
                                                    },
                                                  ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  Expanded(
                                    child: desktop && workHome
                                        ? _buildAgentWelcome(palette)
                                        : ListView.builder(
                                            controller: _scrollController,
                                            padding: const EdgeInsets.all(14),
                                            itemCount:
                                                _messages.length +
                                                ((_isSending ||
                                                        _loadingMessages)
                                                    ? 1
                                                    : (!desktop ? 1 : 0)),
                                            itemBuilder: (context, index) {
                                              if (index == _messages.length) {
                                                if (_loadingMessages) {
                                                  return const _CoderThinking();
                                                }
                                                if (_isSending) {
                                                  return const SizedBox.shrink();
                                                }

                                                return desktop
                                                    ? const SizedBox.shrink()
                                                    : _CoderPreviewCard(
                                                        ready:
                                                            previewState.ready,
                                                        openingPreview:
                                                            _openingPreview,
                                                        message: previewState
                                                            .message,
                                                        onOpen: _openPreview,
                                                      );
                                              }

                                              final message = _messages[index];

                                              return _CoderMessageBubble(
                                                message: message,
                                                palette: palette,
                                                onCopy: _copyMessage,
                                                onEdit: _editMessage,
                                                onFeedback: _feedback,
                                              );
                                            },
                                          ),
                                  ),
                                  if (_pendingAttachments.isNotEmpty)
                                    SizedBox(
                                      height: 50,
                                      child: SingleChildScrollView(
                                        scrollDirection: Axis.horizontal,
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 12,
                                        ),
                                        child: Row(
                                          children: _pendingAttachments.map((
                                            file,
                                          ) {
                                            return Padding(
                                              padding: const EdgeInsets.only(
                                                right: 6,
                                              ),
                                              child: InputChip(
                                                avatar: const Icon(
                                                  LucideIcons.fileText,
                                                  size: 16,
                                                ),
                                                label: Text(
                                                  file.name,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                ),
                                                onDeleted: () {
                                                  if (!mounted) return;
                                                  setState(
                                                    () => _pendingAttachments
                                                        .remove(file),
                                                  );
                                                },
                                              ),
                                            );
                                          }).toList(),
                                        ),
                                      ),
                                    ),
                                  if (_overthink)
                                    const Padding(
                                      padding: EdgeInsets.only(top: 6),
                                      child: Align(
                                        alignment: Alignment.centerLeft,
                                        child: Padding(
                                          padding: EdgeInsets.symmetric(
                                            horizontal: 16,
                                          ),
                                          child: Chip(
                                            avatar: Icon(
                                              LucideIcons.brain,
                                              size: 16,
                                            ),
                                            label: Text('Sobrepensar activado'),
                                          ),
                                        ),
                                      ),
                                    ),
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                      12,
                                      7,
                                      12,
                                      12,
                                    ),
                                    child: Container(
                                      padding: const EdgeInsets.fromLTRB(
                                        5,
                                        4,
                                        5,
                                        4,
                                      ),
                                      decoration: BoxDecoration(
                                        color: palette.surface,
                                        borderRadius: BorderRadius.circular(25),
                                        border: Border.all(
                                          color: palette.border,
                                        ),
                                      ),
                                      child: Row(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.end,
                                        children: [
                                          SizedBox(
                                            width: 36,
                                            height: 40,
                                            child: IconButton(
                                              tooltip: 'Más herramientas',
                                              onPressed: _isSending
                                                  ? null
                                                  : _openAddMenu,
                                              padding: EdgeInsets.zero,
                                              icon: Icon(
                                                LucideIcons.plus,
                                                color: palette.textSecondary,
                                                size: 21,
                                              ),
                                            ),
                                          ),
                                          Expanded(
                                            child: Padding(
                                              padding:
                                                  const EdgeInsets.fromLTRB(
                                                    3,
                                                    10,
                                                    3,
                                                    10,
                                                  ),
                                              child: Focus(
                                                onKeyEvent: (node, event) {
                                                  if (event is KeyDownEvent &&
                                                      event.logicalKey ==
                                                          LogicalKeyboardKey
                                                              .enter &&
                                                      !HardwareKeyboard
                                                          .instance
                                                          .isShiftPressed) {
                                                    if (!_isSending) {
                                                      _sendMessage();
                                                    }
                                                    return KeyEventResult
                                                        .handled;
                                                  }
                                                  return KeyEventResult.ignored;
                                                },
                                                child: TextField(
                                                  controller:
                                                      _messageController,
                                                  focusNode: _messageFocusNode,
                                                  minLines: 1,
                                                  maxLines: 5,
                                                  textCapitalization:
                                                      TextCapitalization
                                                          .sentences,
                                                  keyboardType:
                                                      TextInputType.multiline,
                                                  textInputAction:
                                                      TextInputAction.send,
                                                  cursorColor: palette.accent,
                                                  style: TextStyle(
                                                    color: palette.textPrimary,
                                                    fontSize: 14,
                                                    height: 1.35,
                                                  ),
                                                  decoration: InputDecoration(
                                                    hintText: AppLocale.t(
                                                      'coder_prompt',
                                                    ),
                                                    hintStyle: TextStyle(
                                                      color: palette
                                                          .textSecondary
                                                          .withValues(
                                                            alpha: 0.78,
                                                          ),
                                                      fontSize: 14,
                                                    ),
                                                    border: InputBorder.none,
                                                    enabledBorder:
                                                        InputBorder.none,
                                                    focusedBorder:
                                                        InputBorder.none,
                                                    isCollapsed: true,
                                                    contentPadding:
                                                        EdgeInsets.zero,
                                                  ),
                                                  onSubmitted: (_) {
                                                    if (!_isSending) {
                                                      _sendMessage();
                                                    }
                                                  },
                                                ),
                                              ),
                                            ),
                                          ),
                                          SizedBox(
                                            width: 36,
                                            height: 40,
                                            child: IconButton(
                                              tooltip: _isListening
                                                  ? AppLocale.t(
                                                      'stop_dictation',
                                                    )
                                                  : AppLocale.t(
                                                      'dictate_message',
                                                    ),
                                              onPressed: _isSending
                                                  ? null
                                                  : _toggleListening,
                                              padding: EdgeInsets.zero,
                                              icon: Icon(
                                                _isListening
                                                    ? LucideIcons.micOff
                                                    : LucideIcons.mic,
                                                color: _isListening
                                                    ? palette.accent
                                                    : palette.textSecondary,
                                                size: 21,
                                              ),
                                            ),
                                          ),
                                          Padding(
                                            padding: const EdgeInsets.only(
                                              left: 2,
                                              right: 1,
                                              bottom: 1,
                                            ),
                                            child: IconButton.filled(
                                              tooltip: _isSending
                                                  ? AppLocale.t('stop')
                                                  : AppLocale.t('send'),
                                              style: IconButton.styleFrom(
                                                minimumSize: const Size(42, 42),
                                                fixedSize: const Size(42, 42),
                                                padding: EdgeInsets.zero,
                                                backgroundColor: palette.accent,
                                                foregroundColor: Colors.white,
                                                shape: const CircleBorder(),
                                              ),
                                              onPressed: _isSending
                                                  ? _cancelGeneration
                                                  : _sendMessage,
                                              icon: Icon(
                                                _isSending
                                                    ? LucideIcons.square
                                                    : LucideIcons.arrowUp,
                                                size: 19,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                  if (_savedZipPath != null)
                                    Padding(
                                      padding: const EdgeInsets.only(bottom: 6),
                                      child: Text(
                                        '${AppLocale.t('zip_saved')} $_savedZipPath',
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: palette.textSecondary,
                                          fontSize: 11,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                          if (desktop &&
                              _showDesktopEditor &&
                              _hasCompletedCoderTurn &&
                              !_isSending)
                            const SizedBox(width: 12),
                          if (desktop &&
                              _showDesktopEditor &&
                              _hasCompletedCoderTurn &&
                              !_isSending)
                            Expanded(
                              flex: 3,
                              child: Container(
                                clipBehavior: desktop
                                    ? Clip.antiAlias
                                    : Clip.none,
                                decoration: desktop
                                    ? BoxDecoration(
                                        color: palette.surface,
                                        border: Border.all(
                                          color: palette.border,
                                        ),
                                        borderRadius: BorderRadius.circular(8),
                                      )
                                    : null,
                                child: _desktopSelectedFile == null
                                    ? Container(
                                        color: palette.background,
                                        alignment: Alignment.center,
                                        child: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(
                                              LucideIcons.fileCode2,
                                              size: 30,
                                              color: palette.textSecondary,
                                            ),
                                            const SizedBox(height: 12),
                                            Text(
                                              'Selecciona un archivo para editarlo',
                                              style: TextStyle(
                                                color: palette.textSecondary,
                                                fontSize: 13,
                                              ),
                                            ),
                                          ],
                                        ),
                                      )
                                    : CoderEditorScreen(
                                        key: ValueKey(_desktopSelectedFile!.id),
                                        projectId: widget.projectId,
                                        projectName: widget.projectName,
                                        file: _desktopSelectedFile!,
                                        embedded: true,
                                        onFileChanged: _updateDesktopFile,
                                        onPreviewRequested: _openPreview,
                                        onDiffRequested:
                                            _pendingChangeProposal == null
                                            ? null
                                            : _openChangesDiff,
                                        onTerminalRequested: _openLocalTerminal,
                                        showWorkspaceTabs: true,
                                      ),
                              ),
                            ),
                          if (desktop) const SizedBox(width: 20),
                        ],
                      ),
              ),
            ],
          ),
        ),
        bottomNavigationBar: desktop
            ? null
            : NavigationBar(
                selectedIndex: selectedMobileDestinationIndex < 0
                    ? 0
                    : selectedMobileDestinationIndex,
                onDestinationSelected: (index) {
                  if (!mounted ||
                      index < 0 ||
                      index >= mobileDestinationTabs.length) {
                    return;
                  }
                  FocusManager.instance.primaryFocus?.unfocus();
                  setState(
                    () => _mobileCoderTab = mobileDestinationTabs[index],
                  );
                },
                destinations: mobileDestinations,
              ),
      ),
    );
  }

  Widget _buildAgentWelcome(AppPalette palette) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'Conversación con Coder',
            style: TextStyle(
              color: palette.textPrimary,
              fontSize: 16,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Describe qué quieres construir, revisar o corregir en este proyecto.',
            textAlign: TextAlign.center,
            style: TextStyle(color: palette.textSecondary, fontSize: 12),
          ),
        ],
      ),
    ),
  );

  Widget _buildWorkHome(AppPalette palette) {
    final desktop =
        Platform.isWindows ||
        Platform.isLinux ||
        MediaQuery.sizeOf(context).width >= 1100;
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: constraints.maxHeight - 56),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '¿En qué trabajamos?',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: palette.textPrimary,
                      fontSize: desktop ? 27 : 24,
                      fontWeight: FontWeight.w500,
                      letterSpacing: -0.4,
                    ),
                  ),
                  const SizedBox(height: 22),
                  Container(
                    padding: const EdgeInsets.fromLTRB(8, 12, 8, 7),
                    decoration: BoxDecoration(
                      color: palette.surface,
                      borderRadius: BorderRadius.circular(24),
                      border: Border.all(color: palette.border),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.035),
                          blurRadius: 28,
                          offset: const Offset(0, 8),
                        ),
                      ],
                    ),
                    child: Column(
                      children: [
                        TextField(
                          controller: _messageController,
                          focusNode: _messageFocusNode,
                          minLines: 2,
                          maxLines: 6,
                          textCapitalization: TextCapitalization.sentences,
                          keyboardType: TextInputType.multiline,
                          decoration: InputDecoration(
                            hintText: 'Trabaja con Numination',
                            hintStyle: TextStyle(color: palette.textSecondary),
                            border: InputBorder.none,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 10,
                            ),
                          ),
                          onSubmitted: (_) => _sendMessage(),
                        ),
                        Row(
                          children: [
                            TextButton.icon(
                              onPressed: _isSending ? null : _openAddMenu,
                              icon: const Icon(LucideIcons.plus, size: 17),
                              label: const Text('Adjuntar'),
                            ),
                            const Spacer(),
                            TextButton.icon(
                              onPressed: () => setState(
                                () => _approvalRequired = !_approvalRequired,
                              ),
                              icon: Icon(
                                _approvalRequired
                                    ? LucideIcons.checkSquare
                                    : LucideIcons.square,
                                size: 15,
                              ),
                              label: const Text('Solicitar aprobación'),
                            ),
                            IconButton(
                              tooltip: _isListening
                                  ? 'Detener dictado'
                                  : 'Dictar mensaje',
                              onPressed: _isSending ? null : _toggleListening,
                              icon: Icon(
                                _isListening
                                    ? LucideIcons.micOff
                                    : LucideIcons.mic,
                              ),
                            ),
                            IconButton.filled(
                              tooltip: _isSending ? 'Detener' : 'Enviar',
                              onPressed: _isSending
                                  ? _cancelGeneration
                                  : _sendMessage,
                              icon: Icon(
                                _isSending
                                    ? LucideIcons.square
                                    : LucideIcons.arrowUp,
                                size: 19,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      ActionChip(
                        avatar: const Icon(LucideIcons.folder, size: 16),
                        label: Text(
                          widget.projectName,
                          overflow: TextOverflow.ellipsis,
                        ),
                        onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const ProjectsScreen(),
                          ),
                        ),
                      ),
                      ActionChip(
                        avatar: const Icon(LucideIcons.library, size: 16),
                        label: const Text('Archivos'),
                        onPressed: _openWorkFiles,
                      ),
                      ActionChip(
                        avatar: const Icon(LucideIcons.plug, size: 16),
                        label: const Text('Complementos'),
                        onPressed: _openAddMenu,
                      ),
                    ],
                  ),
                  if (_pendingAttachments.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Wrap(
                        alignment: WrapAlignment.center,
                        spacing: 6,
                        children: _pendingAttachments
                            .map(
                              (file) => InputChip(
                                avatar: const Icon(
                                  LucideIcons.fileText,
                                  size: 16,
                                ),
                                label: Text(file.name),
                                onDeleted: () => setState(
                                  () => _pendingAttachments.remove(file),
                                ),
                              ),
                            )
                            .toList(),
                      ),
                    ),
                  if (_errorText != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(
                        _errorText!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.red),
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
}

class _CoderMessageBubble extends ConsumerWidget {
  const _CoderMessageBubble({
    required this.message,
    required this.palette,
    required this.onCopy,
    required this.onEdit,
    required this.onFeedback,
  });

  final _CoderMessage message;
  final AppPalette palette;
  final ValueChanged<_CoderMessage> onCopy;
  final ValueChanged<_CoderMessage> onEdit;
  final void Function(_CoderMessage, String) onFeedback;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Align(
      alignment: message.fromUser
          ? Alignment.centerRight
          : Alignment.centerLeft,
      child: Container(
        width: double.infinity,
        margin: const EdgeInsets.symmetric(vertical: 5),
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * .9,
        ),
        child: Column(
          crossAxisAlignment: message.fromUser
              ? CrossAxisAlignment.end
              : CrossAxisAlignment.start,
          children: [
            if (message.fromUser)
              Align(
                alignment: Alignment.centerRight,
                widthFactor: 1,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: MediaQuery.sizeOf(context).width * 0.78,
                  ),
                  child: IntrinsicWidth(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: palette.accent.withValues(alpha: 0.13),
                        borderRadius: const BorderRadius.only(
                          topLeft: Radius.circular(18),
                          topRight: Radius.circular(18),
                          bottomLeft: Radius.circular(18),
                          bottomRight: Radius.circular(5),
                        ),
                        border: Border.all(
                          color: palette.accent.withValues(alpha: 0.24),
                        ),
                      ),
                      child: SelectableText(
                        message.text,
                        style: TextStyle(
                          color: palette.textPrimary,
                          fontSize: 15,
                          height: 1.45,
                        ),
                      ),
                    ),
                  ),
                ),
              )
            else
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  color: palette.surface,
                  borderRadius: BorderRadius.circular(15),
                  border: Border.all(
                    color: palette.border,
                    width: 1,
                  ),
                ),
                child: AiResponse(
                  text: message.text,
                  palette: palette,
                  animateCharacters: message.animateCharacters,
                ),
              ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (message.fromUser)
                  IconButton(
                    tooltip: 'Editar',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => onEdit(message),
                    icon: const Icon(LucideIcons.pencil, size: 17),
                  ),
                IconButton(
                  tooltip: 'Copiar',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => onCopy(message),
                  icon: const Icon(LucideIcons.copy, size: 17),
                ),
                if (!message.fromUser) ...[
                  IconButton(
                    tooltip: 'Buena respuesta',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => onFeedback(message, 'positive'),
                    icon: const Icon(LucideIcons.thumbsUp, size: 17),
                  ),
                  IconButton(
                    tooltip: 'Reportar respuesta',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => onFeedback(message, 'negative'),
                    icon: const Icon(LucideIcons.thumbsDown, size: 17),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _CoderThinking extends StatefulWidget {
  const _CoderThinking();

  @override
  State<_CoderThinking> createState() => _CoderThinkingState();
}

class _CoderThinkingState extends State<_CoderThinking>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        return Align(
          alignment: Alignment.centerLeft,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: List.generate(3, (index) {
                final phase = (_controller.value * 3 - index).abs();

                return Opacity(
                  opacity: (1 - phase).clamp(.25, 1.0),
                  child: Container(
                    width: 7,
                    height: 7,
                    margin: const EdgeInsets.symmetric(horizontal: 3),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.onSurface,
                      shape: BoxShape.circle,
                    ),
                  ),
                );
              }),
            ),
          ),
        );
      },
    );
  }
}


class _DesktopModeSwitch extends StatelessWidget {
  const _DesktopModeSwitch({
    required this.codeSelected,
    required this.palette,
    required this.onCode,
    required this.onChat,
    this.width = 196,
  });

  final bool codeSelected;
  final AppPalette palette;
  final VoidCallback onCode;
  final VoidCallback onChat;
  final double width;

  @override
  Widget build(BuildContext context) {
    Widget option({
      required String label,
      required IconData icon,
      required bool selected,
      required VoidCallback onTap,
    }) {
      return Expanded(
        child: InkWell(
          borderRadius: BorderRadius.circular(22),
          onTap: onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOut,
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 7),
            decoration: BoxDecoration(
              color: selected ? const Color(0xFFF3F3F1) : Colors.transparent,
              borderRadius: BorderRadius.circular(22),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  icon,
                  size: 14,
                  color: selected ? const Color(0xFF171717) : palette.textSecondary,
                ),
                const SizedBox(width: 7),
                Text(
                  label,
                  style: TextStyle(
                    color: selected ? const Color(0xFF171717) : palette.textSecondary,
                    fontSize: 12,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Container(
      width: width,
      height: 36,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: const Color(0xFF242424),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: const Color(0xFF343434)),
      ),
      child: Row(
        children: [
          option(
            label: 'Código',
            icon: LucideIcons.code2,
            selected: codeSelected,
            onTap: onCode,
          ),
          option(
            label: 'Chat',
            icon: LucideIcons.messagesSquare,
            selected: !codeSelected,
            onTap: onChat,
          ),
        ],
      ),
    );
  }
}

class _CoderCheckerboardPainter extends CustomPainter {
  const _CoderCheckerboardPainter();

  @override
  void paint(Canvas canvas, Size size) {
    const tile = 18.0;
    final basePaint = Paint()..color = const Color(0xFF171717);
    final alternatePaint = Paint()..color = const Color(0xFF1D1D1D);
    canvas.drawRect(Offset.zero & size, basePaint);

    for (var row = 0; row * tile < size.height; row++) {
      for (var column = 0; column * tile < size.width; column++) {
        if ((row + column).isEven) continue;
        canvas.drawRect(
          Rect.fromLTWH(column * tile, row * tile, tile, tile),
          alternatePaint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _CoderCheckerboardPainter oldDelegate) => false;
}

// -----------------------------------------------------------------------------
// Preview integrado en Coder Chat: tarjeta móvil, WebView, carga y diagnóstico.
// -----------------------------------------------------------------------------

class _CoderPreviewCard extends StatelessWidget {
  const _CoderPreviewCard({
    super.key,
    required this.ready,
    required this.onOpen,
    this.openingPreview = false,
    this.message,
  });

  final bool ready;
  final bool openingPreview;
  final String? message;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final english = Localizations.localeOf(context).languageCode == 'en';
    final messageText = message?.trim() ?? '';

    return Container(
      margin: const EdgeInsets.fromLTRB(2, 10, 2, 14),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            scheme.surfaceContainerHighest.withValues(alpha: .72),
            scheme.surface.withValues(alpha: .96),
          ],
        ),
        border: Border.all(color: scheme.outline.withValues(alpha: .22)),
        boxShadow: [
          BoxShadow(
            blurRadius: 28,
            spreadRadius: -12,
            offset: const Offset(0, 14),
            color: Colors.black.withValues(alpha: .28),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(13),
                  color: scheme.primary.withValues(alpha: .12),
                  border: Border.all(
                    color: scheme.primary.withValues(alpha: .22),
                  ),
                ),
                child: Icon(LucideIcons.monitorPlay, color: scheme.primary),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  english ? 'Live preview' : 'Vista previa',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(999),
                  color: ready
                      ? scheme.primary.withValues(alpha: .12)
                      : scheme.surfaceContainerHighest.withValues(alpha: .7),
                ),
                child: Text(
                  ready
                      ? (english ? 'READY' : 'LISTO')
                      : (english ? 'WAITING' : 'ESPERANDO'),
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    letterSpacing: .6,
                    color: ready ? scheme.primary : scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            openingPreview
                ? (english
                      ? 'Checking and opening preview...'
                      : 'Comprobando y abriendo la vista previa...')
                : ready
                ? (english
                      ? 'Open the current version of your project.'
                      : 'Abre la versión actual de tu proyecto.')
                : (messageText.isNotEmpty
                      ? messageText
                      : AppErrorMessages.previewNotReady),
            style: TextStyle(
              fontSize: 13,
              height: 1.35,
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 14),
          SizedBox(
            height: 52,
            child: FilledButton.icon(
              onPressed: openingPreview ? null : onOpen,
              icon: openingPreview
                  ? const SizedBox(
                      width: 19,
                      height: 19,
                      child: NumiLoadingAnimation(),
                    )
                  : const Icon(LucideIcons.play, size: 19),
              label: Text(
                openingPreview
                    ? (english ? 'Opening...' : 'Abriendo...')
                    : ready
                    ? (english ? 'Open preview' : 'Abrir vista previa')
                    : (english ? 'Check preview' : 'Comprobar vista previa'),
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
              style: FilledButton.styleFrom(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(15),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CoderPreviewSurface extends StatefulWidget {
  const _CoderPreviewSurface({
    super.key,
    required this.previewUrl,
    required this.projectName,
    this.embedded = false,
  });

  final String previewUrl;
  final String projectName;
  final bool embedded;

  @override
  State<_CoderPreviewSurface> createState() => __CoderPreviewSurfaceState();
}

class _LottiePreviewLoader extends StatelessWidget {
  const _LottiePreviewLoader({required this.loading});

  final bool loading;

  @override
  Widget build(BuildContext context) {
    final english = Localizations.localeOf(context).languageCode == 'en';

    return IgnorePointer(
      child: AnimatedOpacity(
        opacity: loading ? 1 : 0,
        duration: const Duration(milliseconds: 280),
        child: ColoredBox(
          color: const Color(0xFF080A0C),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const NumiSkeleton(kind: NumiSkeletonKind.coderPreview),
                const SizedBox(height: 18),
                Text(
                  english ? 'Building preview' : 'Construyendo vista previa',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  english
                      ? 'Preparing the interface'
                      : 'Preparando la interfaz',
                  style: const TextStyle(
                    color: Color(0xFFADB7C7),
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class __CoderPreviewSurfaceState extends State<_CoderPreviewSurface> {
  late final WebViewController _controller;

  int _progress = 0;
  bool _loading = true;
  String? _error;

  bool get _english => Localizations.localeOf(context).languageCode == 'en';

  @override
  void initState() {
    super.initState();

    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(const Color(0xFF080A0C))
      ..setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (request) {
            final destination = Uri.tryParse(request.url);
            final initial = Uri.tryParse(widget.previewUrl.trim());
            if (destination == null ||
                destination.scheme != 'https' ||
                destination.host.isEmpty ||
                destination.userInfo.isNotEmpty) {
              return NavigationDecision.prevent;
            }

            if (initial != null &&
                destination.scheme == initial.scheme &&
                destination.host == initial.host &&
                destination.port == initial.port) {
              return NavigationDecision.navigate;
            }

            unawaited(_openNavigationExternally(destination));
            return NavigationDecision.prevent;
          },
          onProgress: (progress) {
            if (!mounted) {
              return;
            }

            setState(() {
              _progress = progress;
              // La carga termina cuando acaba la inspección del DOM,
              // no simplemente cuando el WebView llega al 100 %.
              _loading = true;
            });
          },
          onPageStarted: (_) {
            if (!mounted) {
              return;
            }

            setState(() {
              _loading = true;
              _error = null;
              _progress = 0;
            });
          },
          onPageFinished: (_) {
            if (!mounted) return;
            setState(() {
              _loading = true;
              _progress = 0;
            });
            _inspectLoadedPage();
          },
          onWebResourceError: (error) {
            if (error.isForMainFrame == false || !mounted) {
              return;
            }

            setState(() {
              _loading = false;
              _error = AppErrorMessages.previewLoadFailed;
            });
          },
        ),
      );

    _loadPreview();
  }

  Future<void> _openNavigationExternally(Uri uri) async {
    try {
      final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!opened && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(AppErrorMessages.previewLoadFailed)),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(AppErrorMessages.previewLoadFailed)),
        );
      }
    }
  }

  Future<void> _loadPreview() async {
    final uri = Uri.tryParse(widget.previewUrl.trim());

    if (uri == null ||
        uri.host.isEmpty ||
        uri.scheme != 'https' ||
        uri.userInfo.isNotEmpty) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = AppErrorMessages.previewInvalidAddress;
        });
      }

      return;
    }

    try {
      await _controller.loadRequest(uri);
    } catch (_) {
      if (!mounted) {
        return;
      }

      setState(() {
        _loading = false;
        _error = AppErrorMessages.previewLoadFailed;
      });
    }
  }

  String _stringResult(Object? value) {
    var result = value?.toString() ?? '';

    if (result.length >= 2 && result.startsWith('"') && result.endsWith('"')) {
      try {
        final decoded = jsonDecode(result);

        if (decoded is String) {
          result = decoded;
        }
      } catch (_) {
        // Conserva el resultado original si no es JSON válido.
      }
    }

    return result;
  }

  Future<void> _inspectLoadedPage() async {
    try {
      // React puede tardar en montar el DOM. No declaramos la
      // página vacía tras una única comprobación demasiado pronto.
      for (var attempt = 0; attempt < 14; attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 400));

        if (!mounted) return;

        final probeValue = await _controller.runJavaScriptReturningResult(
          'JSON.stringify({'
          'body: document.body ? document.body.innerText : "",'
          'runtimeError: document.getElementById("numi-error")'
          '? document.getElementById("numi-error").innerText : "",'
          'rootChildren: (document.getElementById("root") || '
          'document.querySelector("main") || document.body).children.length,'
          'rootVisible: (() => {'
          'const root = document.getElementById("root") || '
          'document.querySelector("main") || document.body;'
          'if (!root || (root.children.length === 0 && '
          '!((root.innerText || "").trim()))) return false;'
          'const rect = root.getBoundingClientRect();'
          'const style = window.getComputedStyle(root);'
          'return rect.width > 0 && rect.height > 0 && '
          'style.display !== "none" && '
          'style.visibility !== "hidden";'
          '})()'
          '})',
        );

        final decoded = jsonDecode(_stringResult(probeValue));

        if (decoded is! Map) {
          throw const FormatException(
            'El WebView devolvió un diagnóstico inválido.',
          );
        }

        final body = (decoded['body']?.toString() ?? '').trim();
        final runtimeError = (decoded['runtimeError']?.toString() ?? '').trim();

        final visibleText = [
          if (body.isNotEmpty) body,
          if (runtimeError.isNotEmpty) runtimeError,
        ].join('\n');

        final lower = visibleText.toLowerCase();

        String? detectedError;

        if (lower.contains('requested path is invalid')) {
          detectedError = AppErrorMessages.previewInvalidAddress;
        } else if (lower.contains('preview no autorizado') ||
            lower.contains('preview unauthorized') ||
            (lower.contains('token') && lower.contains('expired'))) {
          detectedError = AppErrorMessages.previewExpired;
        } else if (lower.contains('proyecto no encontrado') ||
            lower.contains('project not found')) {
          detectedError = AppErrorMessages.previewProjectMissing;
        } else if (lower.contains('proyecto no previewable') ||
            lower.contains('no contiene una aplicación vite') ||
            lower.contains('project is not previewable')) {
          detectedError = AppErrorMessages.previewNotReady;
        } else if (lower.startsWith('{"error"') ||
            lower.startsWith('{"message"')) {
          detectedError = AppErrorMessages.previewInvalidAddress;
        } else if (lower.contains('numination preview') &&
            (lower.contains('error:') ||
                lower.contains('no se pudo resolver') ||
                lower.contains('dependencia externa'))) {
          detectedError = AppErrorMessages.fromPreviewRuntime(visibleText);
        }

        if (detectedError != null) {
          if (!mounted) return;

          setState(() {
            _loading = false;
            _progress = 100;
            _error = detectedError;
          });
          return;
        }

        final rootChildren = decoded['rootChildren'] is num
            ? (decoded['rootChildren'] as num).toInt()
            : 0;

        final rootVisible = decoded['rootVisible'] == true;

        if (rootChildren > 0 && rootVisible) {
          if (!mounted) return;

          setState(() {
            _loading = false;
            _progress = 100;
            _error = null;
          });
          return;
        }
      }

      if (!mounted) return;

      setState(() {
        _loading = false;
        _progress = 100;
        _error = AppErrorMessages.previewDidNotRender;
      });
    } catch (_) {
      // Antes este fallo se ignoraba y se mostraba una página vacía.
      if (!mounted) return;

      setState(() {
        _loading = false;
        _progress = 100;
        _error = AppErrorMessages.previewLoadFailed;
      });
    }
  }

  Future<void> _openExternal() async {
    final uri = Uri.tryParse(widget.previewUrl.trim());

    if (uri == null ||
        uri.host.isEmpty ||
        uri.scheme != 'https' ||
        uri.userInfo.isNotEmpty) {
      if (mounted) {
        setState(() {
          _error = AppErrorMessages.previewInvalidAddress;
        });
      }

      return;
    }

    try {
      final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);

      if (!opened && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(AppErrorMessages.previewLoadFailed)),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(AppErrorMessages.previewLoadFailed)),
        );
      }
    }
  }

  void _reload() {
    setState(() {
      _error = null;
      _loading = true;
      _progress = 0;
    });

    _loadPreview();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      backgroundColor: const Color(0xFF080A0C),
      appBar: widget.embedded ? null : AppBar(
        titleSpacing: 4,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.projectName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
            ),
            Text(
              _english
                  ? 'Preview · Vite + React'
                  : 'Vista previa · Vite + React',
              style: const TextStyle(fontSize: 11),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: _english ? 'Reload' : 'Recargar',
            onPressed: _reload,
            icon: const Icon(LucideIcons.refreshCw),
          ),
          IconButton(
            tooltip: _english
                ? 'Open outside Numination'
                : 'Abrir fuera de Numination',
            onPressed: _openExternal,
            icon: const Icon(LucideIcons.externalLink),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: Column(
        children: [
          if (_loading)
            LinearProgressIndicator(
              value: _progress > 0 ? _progress / 100 : null,
              minHeight: 2,
            )
          else
            const SizedBox(height: 2),
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                _error != null
                    ? Center(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.all(24),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 440),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  LucideIcons.triangleAlert,
                                  size: 38,
                                  color: scheme.error,
                                ),
                                const SizedBox(height: 14),
                                Text(
                                  _english
                                      ? 'Preview could not be displayed'
                                      : 'No se pudo mostrar la vista previa',
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    fontSize: 17,
                                    fontWeight: FontWeight.w800,
                                    color: Colors.white,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  _error!,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    color: Color(0xFFB9C1C9),
                                    height: 1.45,
                                  ),
                                ),
                                const SizedBox(height: 18),
                                FilledButton.icon(
                                  onPressed: _reload,
                                  icon: const Icon(LucideIcons.refreshCw),
                                  label: Text(
                                    _english ? 'Try again' : 'Reintentar',
                                  ),
                                ),
                                const SizedBox(height: 8),
                                TextButton.icon(
                                  onPressed: _openExternal,
                                  icon: const Icon(LucideIcons.externalLink),
                                  label: Text(
                                    _english
                                        ? 'Open in browser'
                                        : 'Abrir en el navegador',
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      )
                    : ClipRRect(
                        borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(14),
                        ),
                        child: WebViewWidget(controller: _controller),
                      ),
                _LottiePreviewLoader(loading: _loading),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
