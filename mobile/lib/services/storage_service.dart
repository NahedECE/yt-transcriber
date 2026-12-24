import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../config.dart';
import '../models/transcription_models.dart';

class StorageService {
  static const _keyBackendUrl = 'backend_url';
  static const _keyHistory = 'transcription_history';

  Future<String> getBackendUrl() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_keyBackendUrl);
    if (saved == null || saved.trim().isEmpty) {
      return AppConfig.defaultBackendUrl;
    }
    return saved.trim();
  }

  Future<void> setBackendUrl(String url) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyBackendUrl, url.trim());
  }

  Future<List<HistoryItem>> getHistory() async {
    final prefs = await SharedPreferences.getInstance();
    final rawList = prefs.getStringList(_keyHistory) ?? [];
    final items = <HistoryItem>[];
    for (final raw in rawList) {
      try {
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        items.add(HistoryItem.fromJson(decoded));
      } catch (_) {
        // Skip malformed entries safely
      }
    }
    return items;
  }

  Future<void> upsertHistoryItem(HistoryItem item) async {
    final prefs = await SharedPreferences.getInstance();
    final current = await getHistory();
    final filtered = current.where((e) => e.id != item.id).toList();
    filtered.insert(0, item);
    final trimmed = filtered.take(50).toList();
    await prefs.setStringList(
      _keyHistory,
      trimmed.map((e) => jsonEncode(e.toJson())).toList(),
    );
  }

  Future<void> deleteHistoryItem(String id) async {
    final prefs = await SharedPreferences.getInstance();
    final current = await getHistory();
    final filtered = current.where((e) => e.id != id).toList();
    await prefs.setStringList(
      _keyHistory,
      filtered.map((e) => jsonEncode(e.toJson())).toList(),
    );
  }
}
