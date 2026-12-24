enum ExportFormat {
  docx,
  pdf,
  both;

  bool get includeDocx => this == ExportFormat.docx || this == ExportFormat.both;
  bool get includePdf => this == ExportFormat.pdf || this == ExportFormat.both;

  String get label {
    switch (this) {
      case ExportFormat.docx:
        return 'DOCX';
      case ExportFormat.pdf:
        return 'PDF';
      case ExportFormat.both:
        return 'Both';
    }
  }
}

class TranscriptionResult {
  TranscriptionResult({
    required this.jobId,
    required this.title,
    required this.url,
    required this.thumbnailUrl,
    required this.duration,
    required this.language,
    required this.transcript,
    required this.flaggedCount,
    this.docxUrl,
    this.pdfUrl,
  });

  final String jobId;
  final String title;
  final String url;
  final String thumbnailUrl;
  final int duration;
  final String language;
  final String transcript;
  final int flaggedCount;
  final String? docxUrl;
  final String? pdfUrl;

  factory TranscriptionResult.fromJson(
    Map<String, dynamic> json, {
    String sourceUrl = '',
  }) {
    return TranscriptionResult(
      jobId: (json['job_id'] ?? '').toString(),
      title: (json['title'] ?? 'Untitled Video').toString(),
      url: sourceUrl,
      thumbnailUrl: (json['thumbnail_url'] ?? '').toString(),
      duration: (json['duration'] as num?)?.toInt() ?? 0,
      language: (json['language'] ?? 'auto').toString(),
      transcript: (json['transcript'] ?? '').toString(),
      flaggedCount: (json['flagged_count'] as num?)?.toInt() ?? 0,
      docxUrl: json['docx_url'] as String?,
      pdfUrl: json['pdf_url'] as String?,
    );
  }

  TranscriptionResult copyWith({
    String? jobId,
    String? transcript,
    int? flaggedCount,
    String? docxUrl,
    String? pdfUrl,
  }) {
    return TranscriptionResult(
      jobId: jobId ?? this.jobId,
      title: title,
      url: url,
      thumbnailUrl: thumbnailUrl,
      duration: duration,
      language: language,
      transcript: transcript ?? this.transcript,
      flaggedCount: flaggedCount ?? this.flaggedCount,
      docxUrl: docxUrl ?? this.docxUrl,
      pdfUrl: pdfUrl ?? this.pdfUrl,
    );
  }
}

class JobStatus {
  JobStatus({
    required this.jobId,
    required this.step,
    required this.progress,
    required this.message,
    this.result,
    this.error,
  });

  final String jobId;
  final String step;
  final int progress;
  final String message;
  final TranscriptionResult? result;
  final String? error;

  bool get isCompleted => step == 'completed' && result != null;
  bool get isFailed => step == 'failed';

  factory JobStatus.fromJson(
    Map<String, dynamic> json, {
    String sourceUrl = '',
  }) {
    final resultMap = json['result'] as Map<String, dynamic>?;
    return JobStatus(
      jobId: (json['job_id'] ?? '').toString(),
      step: (json['step'] ?? 'queued').toString(),
      progress: (json['progress'] as num?)?.toInt() ?? 0,
      message: (json['message'] ?? '').toString(),
      result: resultMap != null
          ? TranscriptionResult.fromJson(resultMap, sourceUrl: sourceUrl)
          : null,
      error: json['error'] as String?,
    );
  }
}

class HistoryItem {
  HistoryItem({
    required this.id,
    required this.title,
    required this.url,
    required this.language,
    required this.transcript,
    required this.flaggedCount,
    required this.createdAtIso,
    this.docxUrl,
    this.pdfUrl,
    this.localDocxPath,
    this.localPdfPath,
  });

  final String id;
  final String title;
  final String url;
  final String language;
  final String transcript;
  final int flaggedCount;
  final String createdAtIso;
  final String? docxUrl;
  final String? pdfUrl;
  final String? localDocxPath;
  final String? localPdfPath;

  TranscriptionResult toResult() {
    return TranscriptionResult(
      jobId: id,
      title: title,
      url: url,
      thumbnailUrl: '',
      duration: 0,
      language: language,
      transcript: transcript,
      flaggedCount: flaggedCount,
      docxUrl: docxUrl,
      pdfUrl: pdfUrl,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'url': url,
        'language': language,
        'transcript': transcript,
        'flagged_count': flaggedCount,
        'created_at_iso': createdAtIso,
        'docx_url': docxUrl,
        'pdf_url': pdfUrl,
        'local_docx_path': localDocxPath,
        'local_pdf_path': localPdfPath,
      };

  factory HistoryItem.fromJson(Map<String, dynamic> json) {
    return HistoryItem(
      id: (json['id'] ?? '').toString(),
      title: (json['title'] ?? 'Untitled Video').toString(),
      url: (json['url'] ?? '').toString(),
      language: (json['language'] ?? 'auto').toString(),
      transcript: (json['transcript'] ?? '').toString(),
      flaggedCount: (json['flagged_count'] as num?)?.toInt() ?? 0,
      createdAtIso: (json['created_at_iso'] ?? '').toString(),
      docxUrl: json['docx_url'] as String?,
      pdfUrl: json['pdf_url'] as String?,
      localDocxPath: json['local_docx_path'] as String?,
      localPdfPath: json['local_pdf_path'] as String?,
    );
  }

  HistoryItem copyWith({
    String? transcript,
    int? flaggedCount,
    String? docxUrl,
    String? pdfUrl,
    String? localDocxPath,
    String? localPdfPath,
  }) {
    return HistoryItem(
      id: id,
      title: title,
      url: url,
      language: language,
      transcript: transcript ?? this.transcript,
      flaggedCount: flaggedCount ?? this.flaggedCount,
      createdAtIso: createdAtIso,
      docxUrl: docxUrl ?? this.docxUrl,
      pdfUrl: pdfUrl ?? this.pdfUrl,
      localDocxPath: localDocxPath ?? this.localDocxPath,
      localPdfPath: localPdfPath ?? this.localPdfPath,
    );
  }
}
