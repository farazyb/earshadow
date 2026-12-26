import 'package:material_ui/material_ui.dart';

/// Where the computer that makes packs is, and the token it wants.
///
/// Cleartext HTTP is allowed because the service sits on the home network or
/// a Tailscale link; the token still travels with each request.
class ServerScreen extends StatefulWidget {
  const ServerScreen({
    super.key,
    required this.initialUrl,
    required this.initialToken,
    required this.save,
  });

  final String initialUrl;
  final String initialToken;
  final Future<void> Function(String url, String token) save;

  @override
  State<ServerScreen> createState() => _ServerScreenState();
}

class _ServerScreenState extends State<ServerScreen> {
  late final _url = TextEditingController(text: widget.initialUrl);
  late final _token = TextEditingController(text: widget.initialToken);
  bool _saved = false;

  @override
  void dispose() {
    _url.dispose();
    _token.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    await widget.save(_url.text, _token.text);
    if (mounted) setState(() => _saved = true);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Server')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Text(
              'The processing service on your computer turns recordings and '
              'videos into packs.',
            ),
            TextField(
              controller: _url,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(labelText: 'Server address'),
            ),
            TextField(
              controller: _token,
              obscureText: true,
              decoration: const InputDecoration(labelText: 'Access token'),
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _save,
              child: const Text('Save server settings'),
            ),
            if (_saved)
              Semantics(
                liveRegion: true,
                child: const Text('Server settings saved.'),
              ),
          ],
        ),
      ),
    );
  }
}
