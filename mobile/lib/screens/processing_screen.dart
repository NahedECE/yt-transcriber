import 'dart:async';

import 'package:flutter/material.dart';

import '../config.dart';
import '../models/transcription_models.dart';
import '../services/api_service.dart';
import '../services/storage_service.dart';
import 'review_screen.dart';

class ProcessingScreen extends StatefulWidget {
  const ProcessingScreen({
    super.key,
    required this.backendUrl,
    required this.youtubeUrl,
    required this.language,
    required this.format,
  });

  final String backendUrl;
  final String youtubeUrl;
  final String language;
  final ExportFormat format;

  @override
  State<ProcessingScreen> createState() => _ProcessingScreenState();
}

class _ProcessingScreenState extends State<ProcessingScreen> {
  late final ApiService _api;
  final StorageService _storage = StorageService();

  String _currentStep = 'queued';
  String _statusMessage = 'Connecting to transcription server...';
  int _progress = 5;
  bool _isWakingUp = true;
  String? _errorMessage;
  Timer? _pollTimer;
  bool _cancelled = false;

  @override
  void initState() {
    super.initState();
    _api = ApiService(widget.backendUrl);
    _beginJob();
  }

  @override
  void dispose() {
    _cancelled = true;
    _pollTimer?.cancel();
    super.dispose();
  }

  Future<void> _beginJob() async {
    setState(() {
      _currentStep = 'queued';
      _statusMessage = 'Waking up server & starting job...';
      _progress = 5;
      _isWakingUp = true;
      _errorMessage = null;
    });

    try {
      final initial = await _api.startAsyncTranscription(
        url: widget.youtubeUrl,
        language: widget.language,
        format: widget.format,
      );
      if (_cancelled || !mounted) return;

      setState(() {
        _isWakingUp = false;
        _currentStep = initial.step;
        _statusMessage = initial.message;
        _progress = initial.progress;
      });

      _pollTimer = Timer.periodic(AppConfig.pollInterval, (_) {
        _pollOnce(initial.jobId);
      });
    } catch (e) {
      if (_cancelled || !mounted) return;
      setState(() {
        _isWakingUp = false;
        _errorMessage = e.toString();
      });
    }
  }

  Future<void> _pollOnce(String jobId) async {
    if (_cancelled) return;
    try {
      final status = await _api.getJobStatus(
        jobId,
        sourceUrl: widget.youtubeUrl,
      );
      if (_cancelled || !mounted) return;

      if (status.isFailed) {
        _pollTimer?.cancel();
        setState(() {
          _errorMessage = status.error ?? status.message;
        });
        return;
      }

      if (status.isCompleted && status.result != null) {
        _pollTimer?.cancel();
        final result = status.result!;
        await _storage.upsertHistoryItem(
          HistoryItem(
            id: result.jobId,
            title: result.title,
            url: result.url,
            language: result.language,
            transcript: result.transcript,
            flaggedCount: result.flaggedCount,
            createdAtIso: DateTime.now().toIso8601String(),
            docxUrl: result.docxUrl,
            pdfUrl: result.pdfUrl,
          ),
        );
        if (!mounted) return;
        await Navigator.of(context).pushReplacement(
          MaterialPageRoute<void>(
            builder: (_) => ReviewScreen(
              result: result,
              initialFormat: widget.format,
            ),
          ),
        );
        return;
      }

      setState(() {
        _currentStep = status.step;
        _statusMessage = status.message;
        _progress = status.progress;
      });
    } catch (e) {
      if (_cancelled || !mounted) return;
      _pollTimer?.cancel();
      setState(() {
        _errorMessage = e.toString();
      });
    }
  }

  int _stepIndex(String step) {
    switch (step) {
      case 'extracting_audio':
        return 0;
      case 'transcribing':
        return 1;
      case 'verifying':
        return 2;
      case 'exporting':
      case 'completed':
        return 3;
      default:
        return -1;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final activeIdx = _stepIndex(_currentStep);

    final steps = const [
      '1. Extracting Audio',
      '2. Transcribing (Pass 1)',
      '3. Verifying Accuracy (Pass 2)',
      '4. Creating DOCX & PDF',
    ];

    return Scaffold(
      appBar: AppBar(
        title: const Text('Transcribing Video'),
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: _errorMessage != null
              ? _buildErrorView(theme, colorScheme)
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const SizedBox(height: 12),
                    LinearProgressIndicator(
                      value: _progress / 100.0,
                      minHeight: 10,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      _statusMessage,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 24),
                    ...List.generate(steps.length, (idx) {
                      final done = activeIdx > idx || _currentStep == 'completed';
                      final active = activeIdx == idx && _currentStep != 'completed';
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: ListTile(
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                            side: BorderSide(
                              color: active
                                  ? colorScheme.primary
                                  : colorScheme.outlineVariant,
                            ),
                          ),
                          tileColor: active
                              ? colorScheme.primaryContainer.withValues(alpha: 0.35)
                              : null,
                          leading: done
                              ? Icon(Icons.check_circle_rounded,
                                  color: Colors.green.shade600, size: 28)
                              : active
                                  ? const SizedBox(
                                      width: 26,
                                      height: 26,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 3,
                                      ),
                                    )
                                  : Icon(Icons.radio_button_unchecked_rounded,
                                      color: colorScheme.outline, size: 28),
                          title: Text(
                            steps[idx],
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight:
                                  active || done ? FontWeight.w700 : FontWeight.w500,
                            ),
                          ),
                        ),
                      );
                    }),
                    const Spacer(),
                    if (_isWakingUp)
                      Card(
                        color: colorScheme.secondaryContainer,
                        child: const Padding(
                          padding: EdgeInsets.all(14),
                          child: Row(
                            children: [
                              Icon(Icons.cloud_sync_rounded),
                              SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  'Free-tier cloud servers sleep when idle. Waking up can take 30–50 seconds on the first request.',
                                  style: TextStyle(fontSize: 14),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    const SizedBox(height: 12),
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text(
                        'Cancel',
                        style: TextStyle(fontSize: 16),
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }

  Widget _buildErrorView(ThemeData theme, ColorScheme colorScheme) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.error_outline_rounded,
            size: 64,
            color: colorScheme.error,
          ),
          const SizedBox(height: 16),
          Text(
            'Transcription Failed',
            style: theme.textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            _errorMessage!,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyLarge?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 28),
          FilledButton.icon(
            onPressed: _beginJob,
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('Try Again', style: TextStyle(fontSize: 16)),
            style: FilledButton.styleFrom(
              minimumSize: const Size(200, 52),
            ),
          ),
          const SizedBox(height: 12),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Back to Home', style: TextStyle(fontSize: 16)),
          ),
        ],
      ),
    );
  }
}
