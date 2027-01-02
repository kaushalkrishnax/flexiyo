import 'package:file_picker/file_picker.dart';
import 'package:flexiyo/core/theme.dart';
import 'package:flexiyo/features/time_machine/time_machine_controller.dart';
import 'package:flexiyo/widgets/app_popup.dart';
import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

class TimeMachineScreen extends StatefulWidget {
  const TimeMachineScreen({super.key});

  @override
  State<TimeMachineScreen> createState() => _TimeMachineScreenState();
}

class _TimeMachineScreenState extends State<TimeMachineScreen> {
  final TimeMachineController _controller = TimeMachineController();
  final _phraseCtrl = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _phraseCtrl.dispose();
    _controller.dispose();
    super.dispose();
  }

  String _formatSnapshotTime(int epochSeconds) {
    if (epochSeconds <= 0) return 'Unknown date';
    final dt =
        DateTime.fromMillisecondsSinceEpoch(epochSeconds * 1000).toLocal();
    return DateFormat('yyyy MMM dd HH:mm').format(dt);
  }

  Future<void> _pickArchive() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final files = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['zip'],
      );
      if (files.isNotEmpty) {
        final path = files.first.path;
        if (path != null && path.isNotEmpty) {
          await _controller.openArchiveFile(path);
        }
      }
    } catch (e) {
      setState(() => _error = 'Failed to open archive: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _unlock() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _controller.unlockWithPassphrase(_phraseCtrl.text);
      _phraseCtrl.clear();
    } catch (_) {
      setState(() => _error = 'Invalid Key Vault Passphrase for this archive.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _exit() async {
    await _controller.exitSession();
    _phraseCtrl.clear();
    if (mounted) Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    if (kIsWeb) {
      final cs = Theme.of(context).colorScheme;
      return ColoredBox(
        color: Theme.of(context).scaffoldBackgroundColor,
        child: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Material(
                color: cs.surface,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(FlexiyoRadius.lg),
                  side: BorderSide(color: cs.outlineVariant),
                ),
                clipBehavior: Clip.antiAlias,
                child: AppPopup(
                  title: 'Time Machine',
                  subtitle: 'Mobile and desktop only',
                  showCloseButton: false,
                  footer: Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton(
                      onPressed: () => Navigator.of(context).maybePop(),
                      child: const Text('Back'),
                    ),
                  ),
                  child: Text(
                    'Time Machine opens encrypted export archives completely offline and is available in the mobile and desktop apps only.',
                    style: TextStyle(
                      fontSize: FlexiyoText.sizeSm,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        if (!_controller.isArchiveLoaded) {
          return _buildPickScreen();
        }
        if (!_controller.isUnlocked) {
          return _buildUnlockScreen();
        }
        return _buildHubScreen();
      },
    );
  }

  Widget _buildPickScreen() {
    return Scaffold(
      appBar: AppBar(title: const Text('Time Machine')),
      body: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Open a Flexiyo export ZIP archive completely offline. Keys stay strictly in memory and are cleared when you exit.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            if (_error != null) ...[
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 12),
            ],
            FilledButton(
              onPressed: _busy ? null : _pickArchive,
              child: const Text('Select Export ZIP'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildUnlockScreen() {
    final snapshotText = _formatSnapshotTime(_controller.snapshotAt);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Unlock Archive'),
        actions: [
          TextButton(onPressed: _exit, child: const Text('Exit')),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('Snapshot: $snapshotText'),
          const SizedBox(height: 12),
          const Text(
            'Enter the 12-word Key Vault Passphrase that was active at snapshot time.',
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _phraseCtrl,
            maxLines: 3,
            decoration: const InputDecoration(
              labelText: '12-word Key Vault Passphrase',
              border: OutlineInputBorder(),
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(_error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ],
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _busy ? null : _unlock,
            child: _busy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : const Text('Decrypt In Memory'),
          ),
        ],
      ),
    );
  }

  Widget _banner() {
    return Material(
      color: Theme.of(context).colorScheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          children: [
            Expanded(
              child: Text(
                'Time Machine · Read-only snapshot · ${_formatSnapshotTime(_controller.snapshotAt)}',
                style:
                    const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
              ),
            ),
            TextButton(onPressed: _exit, child: const Text('Exit')),
          ],
        ),
      ),
    );
  }

  Widget _buildHubScreen() {
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            _banner(),
            Expanded(
              child: ListView(
                children: [
                  ListTile(
                    leading: const Icon(Icons.person_outline),
                    title: const Text('Profile'),
                    subtitle: Text(
                      '@${_controller.profileInfo?['username'] ?? 'unknown'}',
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => _TimeMachineProfilePage(
                          controller: _controller,
                          banner: _banner(),
                        ),
                      ),
                    ),
                  ),
                  ListTile(
                    leading: const Icon(Icons.photo_library_outlined),
                    title: const Text('Flicks'),
                    subtitle: Text('${_controller.flicks.length} archived'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => _TimeMachineFlicksPage(
                          controller: _controller,
                          banner: _banner(),
                        ),
                      ),
                    ),
                  ),
                  ListTile(
                    leading: const Icon(Icons.chat_bubble_outline),
                    title: const Text('Chats'),
                    subtitle:
                        Text('${_controller.chatsIndex.length} conversations'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => _TimeMachineChatsPage(
                          controller: _controller,
                          banner: _banner(),
                        ),
                      ),
                    ),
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

class _TimeMachineProfilePage extends StatelessWidget {
  const _TimeMachineProfilePage({
    required this.controller,
    required this.banner,
  });

  final TimeMachineController controller;
  final Widget banner;

  Widget _relationTile(
      BuildContext context, String label, List<Map<String, dynamic>> items) {
    return ListTile(
      title: Text(label),
      trailing: Text('${items.length}'),
      onTap: () {
        showModalBottomSheet<void>(
          context: context,
          builder: (_) => ListView.builder(
            itemCount: items.length,
            itemBuilder: (_, i) {
              final item = items[i];
              return ListTile(
                title: Text((item['display_name'] as String?) ??
                    (item['username'] as String? ?? '')),
                subtitle: Text('@${item['username'] ?? ''}'),
              );
            },
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final info = controller.profileInfo ?? const {};
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            banner,
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Text(
                    (info['display_name'] as String?) ??
                        '@${info['username'] ?? ''}',
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                  Text('@${info['username'] ?? ''}'),
                  if ((info['bio'] as String?)?.isNotEmpty ?? false) ...[
                    const SizedBox(height: 8),
                    Text(info['bio'] as String),
                  ],
                  const Divider(height: 24),
                  _relationTile(context, 'Followers', controller.followers),
                  _relationTile(context, 'Following', controller.following),
                  _relationTile(
                      context, 'Close Friends', controller.closeFriends),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TimeMachineFlicksPage extends StatelessWidget {
  const _TimeMachineFlicksPage({
    required this.controller,
    required this.banner,
  });

  final TimeMachineController controller;
  final Widget banner;

  @override
  Widget build(BuildContext context) {
    final items = controller.flicks;
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            banner,
            Expanded(
              child: ListView.builder(
                itemCount: items.length,
                itemBuilder: (context, index) {
                  final flick = items[index];
                  final media = flick['media'] as Map<String, dynamic>?;
                  final expired = media?['media_expired'] == true;
                  final mediaId = media?['media_id'] as String?;
                  final captionObj =
                      flick['encrypted_caption'] as Map<String, dynamic>?;
                  final reactions = (flick['reactions'] as List?)
                          ?.whereType<Map<String, dynamic>>()
                          .toList() ??
                      const [];

                  return Card(
                    margin: const EdgeInsets.all(12),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (expired || mediaId == null)
                            const Padding(
                              padding: EdgeInsets.symmetric(vertical: 20),
                              child: Center(
                                  child: Text('Media expired before snapshot')),
                            )
                          else
                            FutureBuilder<Uint8List?>(
                              future: controller.readArchiveMediaBytes(
                                '${controller.profileId}/flicks/media/$mediaId',
                              ),
                              builder: (_, snap) {
                                final bytes = snap.data;
                                if (snap.connectionState ==
                                    ConnectionState.waiting) {
                                  return const Center(
                                      child: CircularProgressIndicator());
                                }
                                if (bytes == null) {
                                  return const Text(
                                      'Media expired before snapshot');
                                }
                                return Text(
                                    'Encrypted media blob (${bytes.length} bytes)');
                              },
                            ),
                          const SizedBox(height: 8),
                          if (captionObj?['legacy_caption'] != null)
                            Text(captionObj!['legacy_caption'] as String),
                          TextButton(
                            onPressed: () {
                              showModalBottomSheet<void>(
                                context: context,
                                builder: (_) => ListView.builder(
                                  itemCount: reactions.length,
                                  itemBuilder: (_, i) {
                                    final r = reactions[i];
                                    return ListTile(
                                      title: Text('@${r['username'] ?? ''}'),
                                      trailing: Text('${r['reaction'] ?? ''}'),
                                    );
                                  },
                                ),
                              );
                            },
                            child: Text('Reactions (${reactions.length})'),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TimeMachineChatsPage extends StatelessWidget {
  const _TimeMachineChatsPage({
    required this.controller,
    required this.banner,
  });

  final TimeMachineController controller;
  final Widget banner;

  @override
  Widget build(BuildContext context) {
    final chats = controller.chatsIndex;
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            banner,
            Expanded(
              child: ListView.builder(
                itemCount: chats.length,
                itemBuilder: (context, index) {
                  final chat = chats[index];
                  final chatId = chat['chat_id'] as String;
                  final participants = (chat['participants'] as List?)
                          ?.whereType<Map<String, dynamic>>()
                          .map((p) => '@${p['username']}')
                          .join(', ') ??
                      chatId;
                  return ListTile(
                    title: Text(participants),
                    subtitle: Text('${chat['message_count'] ?? 0} messages'),
                    trailing: chat['is_blocked'] == true
                        ? const Text('Blocked')
                        : null,
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => _TimeMachineChatThreadPage(
                          controller: controller,
                          banner: banner,
                          chatId: chatId,
                          pageCount: (chat['page_count'] as num?)?.toInt() ?? 0,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TimeMachineChatThreadPage extends StatefulWidget {
  const _TimeMachineChatThreadPage({
    required this.controller,
    required this.banner,
    required this.chatId,
    required this.pageCount,
  });

  final TimeMachineController controller;
  final Widget banner;
  final String chatId;
  final int pageCount;

  @override
  State<_TimeMachineChatThreadPage> createState() =>
      _TimeMachineChatThreadPageState();
}

class _TimeMachineChatThreadPageState
    extends State<_TimeMachineChatThreadPage> {
  final List<Map<String, dynamic>> _messages = [];
  Map<String, dynamic>? _pinned;
  int _loadedPages = 0;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _loadInitial();
  }

  Future<void> _loadInitial() async {
    final pinned = await widget.controller.loadPinnedMessage(widget.chatId);
    if (mounted) setState(() => _pinned = pinned);
    await _loadNextPage();
  }

  Future<void> _loadNextPage() async {
    if (_loading || _loadedPages >= widget.pageCount) return;
    setState(() => _loading = true);
    final nextPage = _loadedPages + 1;
    final items =
        await widget.controller.loadChatMessagesPage(widget.chatId, nextPage);
    if (mounted) {
      setState(() {
        _messages.addAll(items);
        _loadedPages = nextPage;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            widget.banner,
            if (_pinned != null)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                child: Text('Pinned message: ${_pinned!['message_id']}'),
              ),
            Expanded(
              child: ListView.builder(
                itemCount: _messages.length +
                    (_loadedPages < widget.pageCount ? 1 : 0),
                itemBuilder: (context, index) {
                  if (index >= _messages.length) {
                    return Padding(
                      padding: const EdgeInsets.all(12),
                      child: Center(
                        child: TextButton(
                          onPressed: _loading ? null : _loadNextPage,
                          child: const Text('Load next 500 messages'),
                        ),
                      ),
                    );
                  }
                  final msg = _messages[index];
                  final mediaItems = (msg['media_items'] as List?)
                          ?.whereType<Map<String, dynamic>>()
                          .toList() ??
                      const [];
                  return ListTile(
                    title: Text('${msg['ciphertext'] ?? ''}'),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('From ${msg['sender_profile_id']}'),
                        for (final item in mediaItems)
                          Text(
                            item['media_expired'] == true
                                ? 'Media expired before snapshot'
                                : 'Media: ${item['media_id']} (${item['media_type']})',
                          ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
