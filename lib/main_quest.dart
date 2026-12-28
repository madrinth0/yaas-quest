import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

const _installer = MethodChannel('yaas/quest_installer');

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const QuestYaasApp());
}

class QuestYaasApp extends StatelessWidget {
  const QuestYaasApp({super.key});

  @override
  Widget build(BuildContext context) {
    const seed = Color(0xFF8B9CF7);
    return MaterialApp(
      title: 'YAAS for Quest',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(seedColor: seed, brightness: Brightness.dark),
        scaffoldBackgroundColor: const Color(0xFF101116),
        cardTheme: const CardThemeData(color: Color(0xFF1A1C24), margin: EdgeInsets.zero),
      ),
      home: const QuestHomePage(),
    );
  }
}

class QuestHomePage extends StatefulWidget {
  const QuestHomePage({super.key});

  @override
  State<QuestHomePage> createState() => _QuestHomePageState();
}

class _QuestHomePageState extends State<QuestHomePage> {
  final List<String> _apks = [];
  final List<String> _obbs = [];
  String? _obbFolder;
  bool _busy = false;
  String _status = 'Choose APK files to install apps on this headset.';

  Future<void> _pickFiles() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['apk', 'obb'],
        allowMultiple: true,
        withData: false,
        allowCompression: false,
      );
      if (result == null) return;
      final apkPaths = <String>[];
      final obbPaths = <String>[];
      for (final file in result.files) {
        final path = file.path;
        if (path == null) continue;
        if (path.toLowerCase().endsWith('.apk')) {
          apkPaths.add(path);
        } else if (path.toLowerCase().endsWith('.obb')) {
          obbPaths.add(path);
        }
      }
      setState(() {
        _apks.addAll(apkPaths.where((p) => !_apks.contains(p)));
        _obbs.addAll(obbPaths.where((p) => !_obbs.contains(p)));
        _status = 'Selected ${apkPaths.length} APK(s) and ${obbPaths.length} OBB file(s).';
      });
    } on PlatformException catch (error) {
      _showError(error.message ?? error.code);
    } catch (error) {
      _showError(error.toString());
    }
  }

  Future<void> _install() async {
    if (_apks.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _status = 'Preparing Android install session…';
    });
    try {
      final result = await _installer.invokeMethod<String>('installApks', {'paths': List<String>.of(_apks)});
      setState(() => _status = result ?? 'Install session submitted. Confirm the Android installer prompt.');
    } on PlatformException catch (error) {
      _showError(error.message ?? error.code);
    } catch (error) {
      _showError(error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _chooseObbFolder() async {
    try {
      final folder = await _installer.invokeMethod<String>('pickObbFolder');
      if (folder == null || !mounted) return;
      setState(() {
        _obbFolder = folder;
        _status = 'OBB destination selected. Choose the game’s Android/obb/package folder.';
      });
    } on PlatformException catch (error) {
      _showError(error.message ?? error.code);
    }
  }

  Future<void> _copyObbs() async {
    if (_obbs.isEmpty || _obbFolder == null || _busy) return;
    setState(() {
      _busy = true;
      _status = 'Copying OBB data…';
    });
    try {
      final copied = await _installer.invokeMethod<int>(
        'copyObbFiles',
        {'paths': List<String>.of(_obbs), 'treeUri': _obbFolder},
      );
      setState(() => _status = 'Copied ${copied ?? _obbs.length} OBB file(s).');
    } on PlatformException catch (error) {
      _showError(error.message ?? error.code);
    } catch (error) {
      _showError(error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _showError(String message) {
    if (!mounted) return;
    setState(() => _status = message);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  }

  Widget _fileSection(String title, List<String> files, IconData icon) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Icon(icon, color: Theme.of(context).colorScheme.primary),
              const SizedBox(width: 10),
              Expanded(child: Text(title, style: Theme.of(context).textTheme.titleMedium)),
              Text('${files.length}', style: Theme.of(context).textTheme.labelLarge),
            ]),
            const SizedBox(height: 10),
            if (files.isEmpty)
              Text('No files selected', style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant))
            else
              ...files.asMap().entries.map((entry) => ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.insert_drive_file_outlined),
                title: Text(entry.value.split('/').last, maxLines: 1, overflow: TextOverflow.ellipsis),
                trailing: IconButton(
                  tooltip: 'Remove',
                  onPressed: _busy ? null : () => setState(() => files.removeAt(entry.key)),
                  icon: const Icon(Icons.close),
                ),
              )),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('YAAS'),
        actions: [
          IconButton(tooltip: 'Choose files', onPressed: _busy ? null : _pickFiles, icon: const Icon(Icons.add)),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
              children: [
                Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(22),
                    gradient: LinearGradient(
                      colors: [scheme.primaryContainer.withValues(alpha: .8), scheme.surfaceContainerHighest],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                  ),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Manage apps on your headset', style: Theme.of(context).textTheme.headlineSmall?.copyWith(color: scheme.onSurface)),
                    const SizedBox(height: 8),
                    Text('Install APKs and split APK sets directly on Quest. No computer or ADB connection is needed.', style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
                    const SizedBox(height: 14),
                    FilledButton.icon(onPressed: _busy ? null : _pickFiles, icon: const Icon(Icons.folder_open), label: const Text('Select APK / OBB files')),
                  ]),
                ),
                const SizedBox(height: 16),
                _fileSection('APK packages', _apks, Icons.android),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: _busy || _apks.isEmpty ? null : _install,
                  icon: const Icon(Icons.install_mobile),
                  label: Text(_busy ? 'Working…' : 'Install selected APKs'),
                ),
                const SizedBox(height: 20),
                _fileSection('OBB data', _obbs, Icons.folder_copy_outlined),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: _busy ? null : _chooseObbFolder,
                  icon: const Icon(Icons.folder_open),
                  label: Text(_obbFolder == null ? 'Choose game OBB folder' : 'Change OBB destination'),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: _busy || _obbs.isEmpty || _obbFolder == null ? null : _copyObbs,
                  icon: const Icon(Icons.copy),
                  label: const Text('Copy OBB files'),
                ),
                const SizedBox(height: 20),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Icon(Icons.info_outline, color: scheme.primary),
                      const SizedBox(width: 12),
                      Expanded(child: Text(_status)),
                    ]),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'Android may ask you to allow YAAS to install unknown apps. Protected Android/obb folders may also be blocked by the headset’s file-access rules.',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
