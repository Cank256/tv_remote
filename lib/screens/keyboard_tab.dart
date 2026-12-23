import 'package:material_ui/material_ui.dart';

import '../models.dart';
import '../services/tv_remote.dart';
import '../widgets/remote_controls.dart';

/// Type on the phone; the text goes into the text box focused on the TV
/// (e.g. the YouTube or Netflix search box). Shown as a bottom sheet over
/// the remote, with the phone keyboard open.
class KeyboardSheet extends StatefulWidget {
  final TvRemote remote;

  const KeyboardSheet({super.key, required this.remote});

  /// Opens the sheet above the remote.
  static Future<void> show(BuildContext context, TvRemote remote) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.6),
      builder: (_) => KeyboardSheet(remote: remote),
    );
  }

  @override
  State<KeyboardSheet> createState() => _KeyboardSheetState();
}

class _KeyboardSheetState extends State<KeyboardSheet> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// Sends the text, closes the TV keyboard, and with [search] also presses
  /// Enter so the TV runs the search.
  void _finish({bool search = false}) {
    final remote = widget.remote;
    final text = _controller.text;
    if (remote.isConnected) {
      if (text.isNotEmpty) remote.sendText(text);
      remote.endText();
      if (search && text.isNotEmpty) remote.sendKey(TvKey.enter);
    }
    Navigator.of(context).pop();
  }

  /// Opens YouTube on the TV with the typed text as a search.
  Future<void> _searchYouTube() async {
    final text = _controller.text.trim();
    if (text.isEmpty) return;
    final messenger = ScaffoldMessenger.of(context);
    Navigator.of(context).pop();
    final ok = await widget.remote.searchYouTube(text);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(ok
            ? 'Searching YouTube for "$text"'
            : 'Could not open YouTube search on the TV'),
        duration: const Duration(seconds: 3),
      ));
  }

  @override
  Widget build(BuildContext context) {
    final remote = widget.remote;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: ListenableBuilder(
        listenable: remote,
        builder: (context, _) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Text('TYPE',
                style: TextStyle(
                    color: Colors.white, fontSize: 34, fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            Text(
              remote.tvWantsText
                  ? 'The TV is ready for text: type and tap Done'
                  : remote.supportsYouTubeSearch
                      ? 'Works in TV text boxes such as the web browser and Samsung search. '
                          'YouTube and Netflix use their own on-screen keyboard, which '
                          'phones can\'t type into: for YouTube, use Search YouTube below.'
                      : 'Works in TV text boxes such as search and the web browser. Some '
                          'apps use their own on-screen keyboard, which phones can\'t type into.',
              textAlign: TextAlign.center,
              style: TextStyle(
                  color: remote.tvWantsText ? Colors.greenAccent : const Color(0xFF8A919C),
                  fontSize: 13,
                  height: 1.35),
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.fromLTRB(22, 5, 5, 5),
              decoration: BoxDecoration(
                color: RemoteColors.fill,
                borderRadius: BorderRadius.circular(40),
                border: Border.all(color: RemoteColors.line, width: 2),
              ),
              child: Row(children: [
                Expanded(
                  child: TextField(
                    controller: _controller,
                    autofocus: true,
                    enabled: remote.isConnected,
                    textInputAction: TextInputAction.search,
                    onSubmitted: (_) => _finish(search: true),
                    style: const TextStyle(color: Colors.white, fontSize: 18),
                    cursorColor: Colors.white,
                    decoration: const InputDecoration(
                      border: InputBorder.none,
                      hintText: 'Type for the TV',
                      hintStyle: TextStyle(color: Color(0xFF5A626E)),
                    ),
                  ),
                ),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: RemoteColors.accent,
                    foregroundColor: Colors.white,
                    minimumSize: const Size(110, 52),
                    shape: const StadiumBorder(),
                  ),
                  onPressed: () => _finish(),
                  child: const Text('DONE',
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
                ),
              ]),
            ),
            if (remote.supportsYouTubeSearch) ...[
            const SizedBox(height: 10),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.white,
                side: BorderSide(color: RemoteColors.line, width: 2),
                shape: const StadiumBorder(),
                minimumSize: const Size(0, 46),
              ),
              onPressed: remote.isConnected && remote.supportsYouTubeSearch
                  ? _searchYouTube
                  : null,
              icon: const Icon(Icons.smart_display_rounded, color: Color(0xFFFF3B30)),
              label: const Text('Search YouTube'),
            ),
            ],
          ]),
        ),
      ),
    );
  }
}
