import 'dart:io';

import 'package:dio/dio.dart';
import 'package:path_provider/path_provider.dart';

import '../config.dart';
import '../models/transcription_models.dart';

class ApiException implements Exception {
  ApiException(this.message);
  final String message;

  @override
  String toString() => message;
}

class ApiService {
  ApiService(String baseUrl) : _dio = _createDio(baseUrl);

  final Dio _dio;

  static String normalizeBaseUrl(String raw) {
    var url = raw.trim();
    while (url.endsWith('/')) {
      url = url.substring(0, url.length - 1);
    }
    return url;
  }

  static Dio _createDio(String baseUrl) {
    return Dio(
      BaseOptions(
        baseUrl: normalizeBaseUrl(baseUrl),
        connectTimeout: AppConfig.connectTimeout,
        receiveTimeout: AppConfig.receiveTimeout,
        sendTimeout: const Duration(seconds: 30),
        headers: {'Content-Type': 'application/json'},
      ),
    );
  }

  String _extractErrorMessage(DioException e) {
    final data = e.response?.data;
    if (data is Map<String, dynamic> && data['detail'] != null) {
      return data['detail'].toString();
    }
    if (e.type == DioExceptionType.connectionTimeout ||
        e.type == DioExceptionType.receiveTimeout) {
      return 'The server took too long to respond. If it is waking up from free-tier sleep, please try again in a few seconds.';
    }
    if (e.type == DioExceptionType.connectionError) {
      return 'Cannot reach the server. Check your internet connection or verify the Server URL in Settings.';
    }
    return e.message ?? 'Network request failed.';
  }

  Future<bool> checkHealth() async {
    try {
      final response = await _dio.get<Map<String, dynamic>>('/');
      return response.statusCode == 200 &&
          response.data?['status'] == 'ok';
    } on DioException catch (e) {
      throw ApiException(_extractErrorMessage(e));
    }
  }

  Future<JobStatus> startAsyncTranscription({
    required String url,
    required String language,
    required ExportFormat format,
  }) async {
    try {
      final response = await _dio.post<Map<String, dynamic>>(
        '/transcribe/async',
        data: {
          'url': url,
          'language': language,
          'export_docx': format.includeDocx,
          'export_pdf': format.includePdf,
        },
      );
      return JobStatus.fromJson(response.data!, sourceUrl: url);
    } on DioException catch (e) {
      throw ApiException(_extractErrorMessage(e));
    }
  }

  Future<JobStatus> getJobStatus(
    String jobId, {
    String sourceUrl = '',
  }) async {
    try {
      final response = await _dio.get<Map<String, dynamic>>('/status/$jobId');
      return JobStatus.fromJson(response.data!, sourceUrl: sourceUrl);
    } on DioException catch (e) {
      throw ApiException(_extractErrorMessage(e));
    }
  }

  Future<TranscriptionResult> reExport({
    required TranscriptionResult current,
    required String updatedTranscript,
    required ExportFormat format,
  }) async {
    try {
      final response = await _dio.post<Map<String, dynamic>>(
        '/export',
        data: {
          'title': current.title,
          'url': current.url,
          'language': current.language,
          'transcript': updatedTranscript,
          'export_docx': format.includeDocx,
          'export_pdf': format.includePdf,
        },
      );
      final data = response.data!;
      return current.copyWith(
        jobId: (data['job_id'] ?? current.jobId).toString(),
        transcript: updatedTranscript,
        flaggedCount: (data['flagged_count'] as num?)?.toInt() ?? 0,
        docxUrl: data['docx_url'] as String?,
        pdfUrl: data['pdf_url'] as String?,
      );
    } on DioException catch (e) {
      throw ApiException(_extractErrorMessage(e));
    }
  }

  Future<String> downloadFile(String relativeOrFullUrl) async {
    try {
      final filename = Uri.parse(relativeOrFullUrl).pathSegments.last;
      final dir = await getApplicationDocumentsDirectory();
      final exportsDir = Directory('${dir.path}/exports');
      if (!await exportsDir.exists()) {
        await exportsDir.create(recursive: true);
      }
      final savePath = '${exportsDir.path}/$filename';

      await _dio.download(relativeOrFullUrl, savePath);
      return savePath;
    } on DioException catch (e) {
      throw ApiException(_extractErrorMessage(e));
    }
  }
}
