import 'dart:io';

import 'package:flutter/material.dart';
import 'package:open_filex/open_filex.dart';
import 'package:share_plus/share_plus.dart';

import '../models/transcription_models.dart';
import '../services/api_service.dart';
import '../services/storage_service.dart';

class HighlightVerifyController extends TextEditingController {
  HighlightVerifyController({super.text});

  static final RegExp _verifyRegex = RegExp(r'\[\?verify\]');

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final children = <InlineSpan>[];
    final content = text;
    var lastEnd = 0;

    for (final match in _verifyRegex.allMatches(content)) {
      if (match.start > lastEnd) {
        children.add(
          TextSpan(text: content.substring(lastEnd, match.start), style: style),
        );
      }
      children.add(
        TextSpan(
          text: match.group(0),
          style: style?.copyWith(
            backgroundColor: Colors.amber.shade200,
            color: Colors.brown.shade900,
            fontWeight: FontWeight.w700,
          ),
        ),
      );
      lastEnd = match.end;
    }

    if (lastEnd < content.length) {
      children.add(TextSpan(text: content.substring(lastEnd), style: style));
    }

    return TextSpan(style: style, children: children);
  }
}

class ReviewScreen extends StatefulWidget {
  const ReviewScreen({
    super.key,
    required this.result,
    this.initialFormat = ExportFormat.both,
    this.existingLocalDocx,
    this.existingLocalPdf,
  });

  final TranscriptionResult result;
  final ExportFormat initialFormat;
  final String? existingLocalDocx;
  final String? existingLocalPdf;

  @override
  State<ReviewScreen> createState() => _ReviewScreenState();
}

class _ReviewScreenState extends State<ReviewScreen> {
  final StorageService _storage = StorageService();
  late final HighlightVerifyController _transcriptController;
  late TranscriptionResult _currentResult;

  String? _localDocxPath;
  String? _localPdfPath;
  bool _isRegenerating = false;
  bool _isDownloading = false;
  int _flaggedCount = 0;

  @override
  void initState() {
    super.initState();
    _currentResult = widget.result;
    _localDocxPath = widget.existingLocalDocx;
    _localPdfPath = widget.existingLocalPdf;
    _transcriptController = HighlightVerifyController(
      text: widget.result.transcript,
    );
    _flaggedCount = _countVerifyTags(widget.result.transcript);
    _transcriptController.addListener(() {
      final updatedCount = _countVerifyTags(_transcriptController.text);
      if (updatedCount != _flaggedCount) {
        setState(() => _flaggedCount = updatedCount);
      }
    });
  }

  @override
  void dispose() {
    _transcriptController.dispose();
    super.dispose();
  }

  int _countVerifyTags(String text) {
    return RegExp(r'\[\?verify\]').allMatches(text).length;
  }

  void _jumpToNextVerify() {
    final text = _transcriptController.text;
    final currentPos = _transcriptController.selection.baseOffset;
    var index = text.indexOf('[?verify]', currentPos < 0 ? 0 : currentPos + 1);
    if (index == -1) {
      index = text.indexOf('[?verify]');
    }
    if (index != -1) {
      _transcriptController.selection = TextSelection(
        baseOffset: index,
        extentOffset: index + '[?verify]'.length,
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No [?verify] tags remaining!')),
      );
    }
  }

  Future<void> _saveAndRegenerate() async {
    setState(() => _isRegenerating = true);
    try {
      final backendUrl = await _storage.getBackendUrl();
      final api = ApiService(backendUrl);
      final updated = await api.reExport(
        current: _currentResult,
        updatedTranscript: _transcriptController.text,
        format: widget.initialFormat,
      );

      _localDocxPath = null;
      _localPdfPath = null;

      await _storage.upsertHistoryItem(
        HistoryItem(
          id: updated.jobId,
          title: updated.title,
          url: updated.url,
          language: updated.language,
          transcript: updated.transcript,
          flaggedCount: updated.flaggedCount,
          createdAtIso: DateTime.now().toIso8601String(),
          docxUrl: updated.docxUrl,
          pdfUrl: updated.pdfUrl,
        ),
      );

      if (!mounted) return;
      setState(() {
        _currentResult = updated;
        _flaggedCount = updated.flaggedCount;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Saved changes and regenerated files.'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error: $e')),
      );
    } finally {
      if (mounted) {
        setState(() => _isRegenerating = false);
      }
    }
  }

  Future<String?> _ensureDownloaded({
    required bool isDocx,
  }) async {
    final existingPath = isDocx ? _localDocxPath : _localPdfPath;
    if (existingPath != null && await File(existingPath).exists()) {
      return existingPath;
    }

    final remotePath = isDocx ? _currentResult.docxUrl : _currentResult.pdfUrl;
    if (remotePath == null || remotePath.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '${isDocx ? "DOCX" : "PDF"} was not generated for this job. Tap "Save & Regenerate Files" to create it.',
            ),
          ),
        );
      }
      return null;
    }

    setState(() => _isDownloading = true);
    try {
      final backendUrl = await _storage.getBackendUrl();
      final api = ApiService(backendUrl);
      final savedPath = await api.downloadFile(remotePath);

      if (isDocx) {
        _localDocxPath = savedPath;
      } else {
        _localPdfPath = savedPath;
      }

      await _storage.upsertHistoryItem(
        HistoryItem(
          id: _currentResult.jobId,
          title: _currentResult.title,
          url: _currentResult.url,
          language: _currentResult.language,
          transcript: _transcriptController.text,
          flaggedCount: _flaggedCount,
          createdAtIso: DateTime.now().toIso8601String(),
          docxUrl: _currentResult.docxUrl,
          pdfUrl: _currentResult.pdfUrl,
          localDocxPath: _localDocxPath,
          localPdfPath: _localPdfPath,
        ),
      );

      return savedPath;
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Download failed: $e')),
        );
      }
      return null;
    } finally {
      if (mounted) {
        setState(() => _isDownloading = false);
      }
    }
  }

  Future<void> _openFile(bool isDocx) async {
    final path = await _ensureDownloaded(isDocx: isDocx);
    if (path == null) return;
    final res = await OpenFilex.open(path);
    if (res.type != ResultType.done && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not open file: ${res.message}')),
      );
    }
  }

  Future<void> _shareFile(bool isDocx) async {
    final path = await _ensureDownloaded(isDocx: isDocx);
    if (path == null) return;
    await Share.shareXFiles(
      [XFile(path)],
      text: _currentResult.title,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Review & Export'),
      ),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    _currentResult.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Chip(
                        avatar: const Icon(Icons.translate_rounded, size: 18),
                        label: Text('Language: ${_currentResult.language}'),
                      ),
                      ActionChip(
                        avatar: Icon(
                          _flaggedCount > 0
                              ? Icons.warning_amber_rounded
                              : Icons.verified_rounded,
                          size: 18,
                          color: _flaggedCount > 0
                              ? Colors.amber.shade900
                              : Colors.green.shade700,
                        ),
                        backgroundColor: _flaggedCount > 0
                            ? Colors.amber.shade100
                            : Colors.green.shade50,
                        label: Text(
                          _flaggedCount > 0
                              ? '$_flaggedCount to verify (tap to find)'
                              : 'All verified',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        onPressed: _jumpToNextVerify,
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: TextField(
                  controller: _transcriptController,
                  maxLines: null,
                  expands: true,
                  textAlignVertical: TextAlignVertical.top,
                  style: const TextStyle(fontSize: 16, height: 1.5),
                  decoration: InputDecoration(
                    hintText: 'Transcript...',
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                    filled: true,
                    fillColor: colorScheme.surfaceContainerLowest,
                    contentPadding: const EdgeInsets.all(14),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  FilledButton.icon(
                    onPressed: _isRegenerating ? null : _saveAndRegenerate,
                    icon: _isRegenerating
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.5,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.save_rounded),
                    label: Text(
                      _isRegenerating
                          ? 'Regenerating Files...'
                          : 'Save & Regenerate Files',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(52),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (_isDownloading) ...[
                    const LinearProgressIndicator(),
                    const SizedBox(height: 10),
                  ],
                  Row(
                    children: [
                      if (_currentResult.docxUrl != null) ...[
                        Expanded(
                          child: _FileActionCard(
                            label: 'DOCX',
                            icon: Icons.description_rounded,
                            color: Colors.blue.shade700,
                            onOpen: () => _openFile(true),
                            onShare: () => _shareFile(true),
                          ),
                        ),
                      ],
                      if (_currentResult.docxUrl != null &&
                          _currentResult.pdfUrl != null)
                        const SizedBox(width: 10),
                      if (_currentResult.pdfUrl != null) ...[
                        Expanded(
                          child: _FileActionCard(
                            label: 'PDF',
                            icon: Icons.picture_as_pdf_rounded,
                            color: Colors.red.shade700,
                            onOpen: () => _openFile(false),
                            onShare: () => _shareFile(false),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FileActionCard extends StatelessWidget {
  const _FileActionCard({
    required this.label,
    required this.icon,
    required this.color,
    required this.onOpen,
    required this.onShare,
  });

  final String label;
  final IconData icon;
  final Color color;
  final VoidCallback onOpen;
  final VoidCallback onShare;

  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        child: Column(
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, color: color, size: 22),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                TextButton.icon(
                  onPressed: onOpen,
                  icon: const Icon(Icons.open_in_new_rounded, size: 18),
                  label: const Text('Open'),
                ),
                TextButton.icon(
                  onPressed: onShare,
                  icon: const Icon(Icons.share_rounded, size: 18),
                  label: const Text('Share'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
