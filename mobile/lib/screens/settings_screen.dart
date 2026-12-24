import 'package:flutter/material.dart';

import '../config.dart';
import '../services/api_service.dart';
import '../services/storage_service.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final StorageService _storage = StorageService();
  final TextEditingController _urlController = TextEditingController();
  bool _testing = false;
  String? _statusText;
  bool _statusOk = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _urlController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final url = await _storage.getBackendUrl();
    if (!mounted) return;
    _urlController.text = url;
  }

  Future<void> _save() async {
    final cleaned = ApiService.normalizeBaseUrl(_urlController.text);
    if (cleaned.isEmpty ||
        !(cleaned.startsWith('http://') || cleaned.startsWith('https://'))) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('URL must start with https:// or http://'),
        ),
      );
      return;
    }
    await _storage.setBackendUrl(cleaned);
    _urlController.text = cleaned;
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Server URL saved.')),
    );
  }

  Future<void> _testConnection() async {
    await _save();
    setState(() {
      _testing = true;
      _statusText = null;
    });
    try {
      final api = ApiService(_urlController.text);
      final ok = await api.checkHealth();
      if (!mounted) return;
      setState(() {
        _statusOk = ok;
        _statusText = ok
            ? 'Connected! Server is online and ready.'
            : 'Server responded unexpectedly.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _statusOk = false;
        _statusText = e.toString();
      });
    } finally {
      if (mounted) {
        setState(() => _testing = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Server Settings')),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Backend Server URL',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              const Text(
                'Enter the HTTPS URL of your Render cloud server (no trailing slash).',
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _urlController,
                keyboardType: TextInputType.url,
                decoration: InputDecoration(
                  hintText: AppConfig.defaultBackendUrl,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _testing ? null : _testConnection,
                icon: _testing
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.wifi_tethering_rounded),
                label: Text(_testing ? 'Testing...' : 'Save & Test Connection'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(52),
                ),
              ),
              const SizedBox(height: 10),
              OutlinedButton(
                onPressed: () {
                  _urlController.text = AppConfig.defaultBackendUrl;
                },
                child: const Text('Reset to Default URL'),
              ),
              if (_statusText != null) ...[
                const SizedBox(height: 20),
                Card(
                  color: _statusOk
                      ? Colors.green.shade50
                      : Colors.red.shade50,
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Text(
                      _statusText!,
                      style: TextStyle(
                        color: _statusOk
                            ? Colors.green.shade900
                            : Colors.red.shade900,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
