//
//  file_detail_view.dart
//
//  Full-screen file page shown when a document bubble is tapped, modeled on the reference app's
//  file viewer: a large type glyph + name + size, a live download progress bar
//  (downloaded / total) with a cancel button, then an 打开 (open) button once the
//  download completes. Explicit message downloads join the global task list;
//  progress is tracked from updateFile.
//

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:mithka/l10n/app_localizations.dart';
import '../../components/app_icons.dart';
import '../../components/app_interactive_surface.dart';
import '../../components/document_file_icon.dart';
import '../../components/toast.dart';
import '../../settings/downloads_storage/data_storage_service.dart';
import '../../settings/downloads_storage/desktop_document_download.dart';
import '../../settings/downloads_storage/desktop_download_folder.dart';
import '../../settings/downloads_storage/message_download_saver.dart';
import '../../settings/downloads_storage/retain_download_button.dart';
import '../../tdlib/json_helpers.dart';
import '../../tdlib/td_client.dart';
import '../../tdlib/td_image_loader.dart';
import '../../tdlib/td_models.dart';
import '../../theme/app_theme.dart';
import 'file_opener.dart';
import 'media_download_service.dart';

class FileDetailView extends StatefulWidget {
  const FileDetailView({
    super.key,
    required this.doc,
    this.chatId,
    this.messageId,
    this.accountSlot,
    this.ordinaryDocument = true,
  });
  final MessageDocument doc;
  final int? chatId;
  final int? messageId;
  final int? accountSlot;
  final bool ordinaryDocument;

  @override
  State<FileDetailView> createState() => _FileDetailViewState();
}

class _FileDetailViewState extends State<FileDetailView> {
  StreamSubscription? _sub;
  int _downloaded = 0;
  int _total = 0;
  bool _done = false;
  String? _path;
  late final int _accountSlot;
  Completer<void> _registered = Completer<void>();
  bool _exporting = false;
  bool _external = false;
  String? _error;
  bool _canceling = false;
  OverlayState? _feedbackOverlay;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _feedbackOverlay = Overlay.maybeOf(context, rootOverlay: true);
  }

  void _reportBackgroundError(DesktopDocumentResult result) {
    final overlay = _feedbackOverlay;
    if (result.error != null && overlay != null && overlay.mounted) {
      showToastOverlay(overlay, AppStrings.t(result.error!));
    }
  }

  int get _fileId => widget.doc.file?.id ?? 0;

  @override
  void initState() {
    super.initState();
    _accountSlot = widget.accountSlot ?? TdClient.shared.activeSlot;
    _total = widget.doc.size;
    unawaited(_start());
  }

  void _ready() {
    if (!_registered.isCompleted) _registered.complete();
  }

  void _retry() {
    setState(() {
      _registered = Completer<void>();
      _error = null;
      _path = null;
      _done = _external = false;
      _downloaded = 0;
    });
    unawaited(_start());
  }

  Future<void> _start() async {
    final id = _fileId;
    if (id == 0) return _ready();
    final chatId = widget.chatId;
    final messageId = widget.messageId;
    final managed =
        chatId != null && chatId != 0 && messageId != null && messageId > 0;
    _exporting =
        managed && widget.ordinaryDocument && MediaDownloadService.isSupported;
    _sub = TdClient.shared
        .subscribeAll()
        .where(
          (u) =>
              u.type == 'updateFile' &&
              TdClient.shared.slotForClient(u.integer('@client_id') ?? -1) ==
                  _accountSlot,
        )
        .listen((u) {
          final f = u.obj('file');
          if (f != null && f.integer('id') == id) _apply(f);
        });
    try {
      if (managed && _exporting) {
        final result = await DesktopDocumentDownload.download(
          accountSlot: _accountSlot,
          chatId: chatId,
          messageId: messageId,
          fileId: id,
          name: widget.doc.fileName,
          onStarted: _ready,
        );
        if (!result.useCache) {
          await _sub?.cancel();
          if (!mounted) return _reportBackgroundError(result);
          setState(() {
            _external = _done = result.path != null;
            _path = result.path;
            _error = result.error;
            if (_done) _downloaded = _total;
          });
          if (result.cancelled && !_canceling) {
            await Navigator.of(context).maybePop();
          }
          return;
        }
        _exporting = false;
      }
      final existing = await TdClient.shared.queryForSlot({
        '@type': 'getFile',
        'file_id': id,
      }, _accountSlot);
      _apply(existing);
      if (existing.obj('local')?.boolean('is_downloading_completed') == true) {
        return;
      }
      final resp = managed
          ? await DataStorageService(
              TdClient.shared,
              _accountSlot,
            ).addDownload(fileId: id, chatId: chatId, messageId: messageId)
          : await TdFileCenter.shared.downloadPriorityFile(
              id,
              accountSlot: _accountSlot,
            );
      if (resp != null) _apply(resp);
    } catch (error) {
      if (mounted) showToast(context, error.toString());
    } finally {
      _ready();
    }
  }

  void _apply(Map<String, dynamic> file) {
    if (!mounted || _external) return;
    final local = file.obj('local');
    final size = file.int64('size') ?? 0;
    final exp = size > 0 ? size : file.int64('expected_size') ?? 0;
    final dl = local?.integer('downloaded_size') ?? 0;
    final done = local?.boolean('is_downloading_completed') == true;
    final path = local?.str('path');
    setState(() {
      if (exp > 0) _total = exp;
      _downloaded = dl;
      _done = !_exporting && done && path != null && path.isNotEmpty;
      _path = _done ? path : null;
      if (done && path != null && path.isNotEmpty) {
        _downloaded = _total;
      }
    });
  }

  Future<void> _cancel() async {
    if (_canceling) return;
    setState(() => _canceling = true);
    final id = _fileId;
    try {
      // A fast cancel must not race the addFileToDownloads response and leave
      // a newly registered task running after this page closes.
      await _registered.future;
      if (id != 0 && !_external && _error == null) {
        await DataStorageService(
          TdClient.shared,
          _accountSlot,
        ).pauseDownload(id);
      }
      if (mounted) Navigator.of(context).pop();
    } catch (error) {
      if (mounted) showToast(context, error.toString());
    } finally {
      if (mounted) setState(() => _canceling = false);
    }
  }

  Future<void> _save(int chatId, int messageId) async {
    if (widget.ordinaryDocument) {
      final result = await DesktopDocumentDownload.saveAs(
        accountSlot: _accountSlot,
        chatId: chatId,
        messageId: messageId,
        fileId: _fileId,
        name: widget.doc.fileName,
      );
      final feedback = DesktopDocumentDownload.feedbackFor(result);
      if (!mounted) return _reportBackgroundError(result);
      if (feedback != null) showToast(context, feedback);
      if (result.path != null && !_external) {
        await _sub?.cancel();
        if (!mounted) return;
        setState(() {
          _path = result.path;
          _external = _done = true;
        });
      }
      return;
    }
    final outcome = await MessageDownloadSaver.save(
      desktop: true,
      accountSlot: _accountSlot,
      chatId: chatId,
      messageId: messageId,
      fileId: _fileId,
      name: widget.doc.fileName,
      mimeType: widget.doc.mimeType ?? 'application/octet-stream',
    );
    final feedback = MediaDownloadService.feedbackFor(outcome);
    if (mounted && feedback != null) showToast(context, feedback);
  }

  Future<void> _open() async {
    final p = _path;
    if (p == null) return;
    if (_external) {
      try {
        await DesktopDownloadFolder.withAccess((_) async {
          final verified = await DesktopDocumentDownload.savedPath(
            accountSlot: _accountSlot,
            fileId: _fileId,
          );
          if (!mounted) return;
          if (verified != p) {
            _retry();
            return;
          }
          await openDownloadedFile(
            context,
            p,
            mimeType: widget.doc.mimeType,
            fileName: widget.doc.fileName,
          );
        });
      } catch (_) {
        if (mounted) {
          showToast(context, AppStringKeys.chatSaveFolderAccessFailed);
        }
      }
      return;
    }
    // An APK is always handed over as a package archive. The sender's
    // declared MIME can be `application/octet-stream` (and TDLib's download
    // path does not always keep the extension), which never reaches the
    // package installer.
    final byExtension = mimeForExtension(widget.doc.ext);
    final type = byExtension == apkMime
        ? apkMime
        : (widget.doc.mimeType ?? byExtension);
    await openDownloadedFile(
      context,
      p,
      // What the sender declared beats our guess from the extension: only the
      // declared type reaches the app the file was meant for.
      mimeType: type,
      // The document's own name is the last resort when neither the declared
      // type nor the download path identifies an APK.
      fileName: widget.doc.fileName,
    );
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final progress = _total > 0 ? (_downloaded / _total).clamp(0.0, 1.0) : 0.0;
    return Scaffold(
      backgroundColor: c.background,
      body: SafeArea(
        child: Column(
          children: [
            // Header: back + centered filename.
            SizedBox(
              height: 52,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 56),
                    child: Text(
                      widget.doc.fileName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 17, color: c.textPrimary),
                    ),
                  ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => Navigator.of(context).pop(),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        child: AppIcon(
                          HeroAppIcons.chevronLeft,
                          size: 24,
                          color: c.textPrimary,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const Spacer(),
            _glyph(),
            const SizedBox(height: 18),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 40),
              child: Text(
                widget.doc.fileName,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                  color: c.textPrimary,
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              _bytes(_total),
              style: TextStyle(fontSize: 13, color: c.textSecondary),
            ),
            const Spacer(),
            Padding(
              padding: const EdgeInsets.fromLTRB(28, 0, 28, 52),
              child: _error != null
                  ? Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          AppStrings.t(_error!),
                          textAlign: TextAlign.center,
                          style: TextStyle(color: c.textSecondary),
                        ),
                        const SizedBox(height: 12),
                        AppInteractiveSurface(
                          onTap: _retry,
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Text(
                              AppStrings.t(AppStringKeys.instantViewRetry),
                              style: TextStyle(color: c.linkBlue),
                            ),
                          ),
                        ),
                      ],
                    )
                  : _done
                  ? Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _openButton(),
                        if (MediaDownloadService.isSupported &&
                            widget.chatId != null &&
                            widget.messageId != null)
                          AppInteractiveSurface(
                            semanticLabel: AppStrings.t(
                              AppStringKeys.messageActionSaveAs,
                            ),
                            onTap: () =>
                                _save(widget.chatId!, widget.messageId!),
                            child: Padding(
                              padding: const EdgeInsets.all(9),
                              child: Text(
                                AppStrings.t(AppStringKeys.messageActionSaveAs),
                                style: TextStyle(color: c.linkBlue),
                              ),
                            ),
                          ),
                        const SizedBox(height: 10),
                        RetainDownloadButton(
                          key: ValueKey('file-detail-retain-$_fileId'),
                          accountSlot: _accountSlot,
                          fileId: _fileId,
                          title: widget.doc.fileName,
                          isVideo: false,
                          showLabel: true,
                        ),
                      ],
                    )
                  : _progress(progress),
            ),
          ],
        ),
      ),
    );
  }

  Widget _progress(double p) {
    final c = context.colors;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          AppStrings.t(AppStringKeys.fileDetailDownloadProgress, {
            'value1': _bytes(_downloaded),
            'value2': _bytes(_total),
          }),
          style: TextStyle(fontSize: 13, color: c.textSecondary),
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: LinearProgressIndicator(
                  value: _downloaded > 0 ? p : null,
                  minHeight: 6,
                  backgroundColor: c.divider,
                  valueColor: const AlwaysStoppedAnimation(Color(0xFF8BC34A)),
                ),
              ),
            ),
            const SizedBox(width: 18),
            GestureDetector(
              key: const ValueKey('file-detail-pause'),
              onTap: _canceling ? null : _cancel,
              child: Container(
                width: 34,
                height: 34,
                alignment: Alignment.center,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  color: Color(0xFFFF3B30),
                ),
                child: const AppIcon(
                  HeroAppIcons.xmark,
                  size: 20,
                  color: Colors.white,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _openButton() {
    return GestureDetector(
      onTap: _open,
      child: Container(
        height: 50,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: AppTheme.brand,
          borderRadius: BorderRadius.circular(25),
        ),
        child: Text(
          AppStrings.t(AppStringKeys.fileDetailOpen),
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            color: AppTheme.onBrand,
          ),
        ),
      ),
    );
  }

  /// Large version of the same extension-colored file glyph used in messages.
  Widget _glyph() {
    return SizedBox(
      width: 100,
      height: 100,
      child: Center(
        child: DocumentFileIcon(
          fileName: widget.doc.fileName,
          extension: widget.doc.ext,
          size: 76,
        ),
      ),
    );
  }

  static String _bytes(int b) {
    if (b >= 1 << 20) return '${(b / (1 << 20)).toStringAsFixed(2)}MB';
    if (b >= 1 << 10) return '${(b / (1 << 10)).toStringAsFixed(1)}KB';
    return '${b}B';
  }
}
