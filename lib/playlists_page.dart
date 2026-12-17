part of 'music_home_page.dart';

class PlaylistsPage extends StatelessWidget {
  const PlaylistsPage({super.key, required this.player});

  final PlayerController player;

  Future<void> _confirmDelete(BuildContext context, String name) async {
    final delete = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Delete "$name"?'),
        content: const Text('The songs stay on your phone.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (delete == true) await PlaylistStore.instance.delete(name);
  }

  void _say(BuildContext context, String message) =>
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(message)));

  Future<void> _export(
    BuildContext context,
    String name,
    List<Song> songs,
  ) async {
    try {
      final saved = await MusicLibrary().saveTextFile(
        '$name.m3u',
        'audio/x-mpegurl',
        toM3u(songs),
      );
      if (saved && context.mounted) _say(context, 'Saved $name.m3u');
    } catch (_) {
      if (context.mounted) _say(context, 'The playlist could not be saved.');
    }
  }

  Future<void> _import(BuildContext context) async {
    final String? text;
    try {
      text = await MusicLibrary().openTextFile();
    } catch (_) {
      if (context.mounted) _say(context, 'The file could not be read.');
      return;
    }
    if (text == null || !context.mounted) return;
    final songs = fromM3u(text, player.library);
    if (songs.isEmpty) {
      _say(context, 'None of the songs in that file are on this phone.');
      return;
    }
    final name = await _askPlaylistName(context, action: 'Import');
    if (name == null || name.isEmpty) return;
    await PlaylistStore.instance.replace(name, songs);
    if (context.mounted) {
      _say(context, 'Imported ${_trackCount(songs.length)} as $name');
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = PlaylistStore.instance;
    return Scaffold(
      appBar: AppBar(
        title: const Text('My Playlists'),
        actions: [
          IconButton(
            tooltip: 'Import .m3u playlist',
            onPressed: () => _import(context),
            icon: const Icon(Icons.file_open_outlined),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => openHistoryPlaylist(Navigator.of(context), player),
        icon: const Icon(Icons.history_rounded),
        label: const Text('From history'),
      ),
      body: ListenableBuilder(
        listenable: store,
        builder: (context, _) {
          final names = store.names;
          if (names.isEmpty) {
            return const _LibraryMessage(
              icon: Icons.library_music_rounded,
              title: 'No playlists yet',
              message:
                  'Long-press songs to select them, then tap Add to playlist.',
            );
          }
          return ListView(
            // Clears the From history button.
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 88),
            children: [
              for (final (name, songs) in [
                for (final name in names)
                  (name, store.songsOf(name, player.library)),
              ])
                _CollectionTile(
                  song: songs.firstOrNull,
                  title: name,
                  // Counts songs still on the phone, not every saved entry.
                  subtitle: _trackCount(songs.length),
                  trailing: IconButton(
                    tooltip: 'Delete playlist',
                    onPressed: () => _confirmDelete(context, name),
                    icon: const Icon(Icons.delete_outline_rounded),
                  ),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => ListenableBuilder(
                        listenable: store,
                        builder: (context, _) {
                          final songs = store.songsOf(name, player.library);
                          if (songs.isEmpty) {
                            return Scaffold(
                              appBar: AppBar(title: Text(name)),
                              body: const _LibraryMessage(
                                icon: Icons.queue_music_rounded,
                                title: 'This playlist is empty',
                                message: 'Long-press songs to select them, then tap Add to playlist.',
                              ),
                            );
                          }
                          return SongCollectionPage(
                            title: name,
                            subtitle: _trackCount(songs.length),
                            songs: songs,
                            player: player,
                            playlist: name,
                            actions: [
                              IconButton(
                                tooltip: 'Export as .m3u',
                                onPressed: () => _export(context, name, songs),
                                icon: const Icon(Icons.ios_share_rounded),
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

void openHistoryPlaylist(NavigatorState navigator, PlayerController player) =>
    navigator.push(
      MaterialPageRoute<void>(
        builder: (_) => _HistoryPlaylistPage(player: player),
      ),
    );

/// Picks songs you played in a period and saves them as a playlist.
class _HistoryPlaylistPage extends StatefulWidget {
  const _HistoryPlaylistPage({required this.player});

  final PlayerController player;

  @override
  State<_HistoryPlaylistPage> createState() => _HistoryPlaylistPageState();
}

class _HistoryPlaylistPageState extends State<_HistoryPlaylistPage> {
  List<PlayRecord>? _history;
  HistoryPeriod _period = HistoryPeriod.month;
  List<Song> _songs = const [];

  /// Unticked rather than ticked, so songs start ticked in any period.
  final Set<String> _unticked = {};

  @override
  void initState() {
    super.initState();
    ListeningHistory.instance.load().then((history) {
      if (!mounted) return;
      final current = widget.player.currentListen;
      _history = [...history, ?current];
      _select(_period);
    });
  }

  void _select(HistoryPeriod period) => setState(() {
    final library = widget.player.library;
    _period = period;
    _songs = recentlyPlayed(
      _history!,
      library,
      since: period.since(DateTime.now()),
      limit: library.length,
    );
  });

  List<Song> get _picked => [
    for (final song in _songs)
      if (!_unticked.contains(song.id)) song,
  ];

  Future<void> _save() async {
    final name = await _askPlaylistName(
      context,
      initial: suggestPlaylistName(
        _picked,
        taken: PlaylistStore.instance.names,
      ),
    );
    if (name == null || name.isEmpty || !mounted) return;
    final songs = _picked;
    // Adds to a playlist of that name rather than overwriting it.
    await PlaylistStore.instance.addAll(name, songs);
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text('Added ${_trackCount(songs.length)} to $name')),
      );
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final picked = _picked.length;
    return Scaffold(
      appBar: AppBar(title: const Text('Playlist from history')),
      bottomNavigationBar: _songs.isEmpty
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: FilledButton(
                  onPressed: picked == 0 ? null : _save,
                  child: Text('Create with ${_trackCount(picked)}'),
                ),
              ),
            ),
      body: _history == null
          ? const Center(child: CircularProgressIndicator())
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    children: [
                      for (final period in HistoryPeriod.values)
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ChoiceChip(
                            label: Text(period.label),
                            selected: period == _period,
                            onSelected: (_) => _select(period),
                          ),
                        ),
                    ],
                  ),
                ),
                if (_songs.isEmpty)
                  const Expanded(
                    child: _LibraryMessage(
                      icon: Icons.history_rounded,
                      title: 'Nothing played in this period',
                      message: 'Try a longer one. Skipped songs are left out.',
                    ),
                  )
                else ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 4, 12, 0),
                    child: Row(
                      children: [
                        Expanded(child: Text('$picked of ${_songs.length}')),
                        TextButton(
                          onPressed: () => setState(() {
                            if (picked == _songs.length) {
                              _unticked.addAll(_songs.map((s) => s.id));
                            } else {
                              _unticked.removeAll(_songs.map((s) => s.id));
                            }
                          }),
                          child: Text(
                            picked == _songs.length
                                ? 'Select none'
                                : 'Select all',
                          ),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: ListView.builder(
                      itemCount: _songs.length,
                      itemBuilder: (context, index) {
                        final song = _songs[index];
                        return CheckboxListTile(
                          value: !_unticked.contains(song.id),
                          secondary: NovaArtwork(song: song, size: 46),
                          title: Text(
                            song.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            song.artist,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          onChanged: (ticked) => setState(() {
                            ticked == true
                                ? _unticked.remove(song.id)
                                : _unticked.add(song.id);
                          }),
                        );
                      },
                    ),
                  ),
                ],
              ],
            ),
    );
  }
}

class SmartPlaylistsPage extends StatelessWidget {
  const SmartPlaylistsPage({super.key, required this.player});

  final PlayerController player;

  void _open(
    BuildContext context,
    String title,
    List<Song> Function(List<PlayRecord> history) build,
  ) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) =>
          _SmartPlaylistPage(title: title, player: player, build: build),
    ),
  );

  Future<void> _pickGenre(BuildContext context) async {
    final genres = songsByGenre(player.library);
    final genre = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.7,
        builder: (context, scrollController) => ListView(
          controller: scrollController,
          children: [
            const ListTile(title: Text('Pick a genre')),
            if (genres.isEmpty)
              const ListTile(title: Text('No songs have genre tags.')),
            for (final MapEntry(key: name, value: songs) in genres.entries)
              ListTile(
                title: Text(name),
                trailing: Text(_trackCount(songs.length)),
                onTap: () => Navigator.pop(sheetContext, name),
              ),
          ],
        ),
      ),
    );
    if (genre == null || !context.mounted) return;
    _open(
      context,
      '$genre mix',
      (history) => genreMix(genres[genre]!, history, math.Random()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final library = player.library;
    return Scaffold(
      appBar: AppBar(title: const Text('Smart Playlists')),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          ListTile(
            leading: const Icon(Icons.history_rounded),
            title: const Text('Recently played'),
            subtitle: const Text('Your last 50 songs'),
            onTap: () => _open(
              context,
              'Recently played',
              (history) => recentlyPlayed(history, library),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.new_releases_outlined),
            title: const Text('Newest songs'),
            subtitle: const Text('The 50 songs added to your phone last'),
            onTap: () =>
                _open(context, 'Newest songs', (_) => newestSongs(library)),
          ),
          ListTile(
            leading: const Icon(Icons.history_toggle_off_rounded),
            title: const Text('Rediscover'),
            subtitle: const Text(
              'Songs you played a lot, but not in the last 30 days',
            ),
            onTap: () => _open(
              context,
              'Rediscover',
              (history) => rediscover(history, library, DateTime.now()),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.explore_outlined),
            title: const Text('Never played'),
            subtitle: const Text('50 random songs you have not heard yet'),
            onTap: () => _open(
              context,
              'Never played',
              (history) => neverPlayed(history, library, math.Random()),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.auto_awesome_rounded),
            title: const Text('Genre mix'),
            subtitle: const Text(
              '50 songs from a genre, the ones you will like most first',
            ),
            onTap: () => _pickGenre(context),
          ),
          const Divider(height: 32),
          ListenableBuilder(
            listenable: RulePlaylistStore.instance,
            builder: (context, _) => Column(
              children: [
                for (final playlist in RulePlaylistStore.instance.playlists)
                  ListTile(
                    leading: const Icon(Icons.rule_rounded),
                    title: Text(playlist.name),
                    subtitle: Text(
                      playlist.rules
                          .map(
                            (r) => '${r.field.label} ${r.op.label} ${r.value}',
                          )
                          .join(', '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: () => _open(
                      context,
                      playlist.name,
                      (history) =>
                          applyRules(playlist, library, history, math.Random()),
                    ),
                    trailing: PopupMenuButton<bool>(
                      onSelected: (edit) => edit
                          ? _edit(context, playlist)
                          : RulePlaylistStore.instance.delete(playlist.name),
                      itemBuilder: (_) => const [
                        PopupMenuItem(value: true, child: Text('Edit')),
                        PopupMenuItem(value: false, child: Text('Delete')),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          ListTile(
            leading: const Icon(Icons.add_rounded),
            title: const Text('New smart playlist'),
            subtitle: const Text('Pick songs with your own rules'),
            onTap: () => _edit(context, null),
          ),
        ],
      ),
    );
  }

  void _edit(BuildContext context, RulePlaylist? playlist) =>
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => RulePlaylistEditor(initial: playlist),
        ),
      );
}

/// A generated playlist: shuffle again, or save it to My Playlists.
class _SmartPlaylistPage extends StatefulWidget {
  const _SmartPlaylistPage({
    required this.title,
    required this.player,
    required this.build,
  });

  final String title;
  final PlayerController player;
  final List<Song> Function(List<PlayRecord> history) build;

  @override
  State<_SmartPlaylistPage> createState() => _SmartPlaylistPageState();
}

class _SmartPlaylistPageState extends State<_SmartPlaylistPage> {
  List<PlayRecord>? _history;
  List<Song> _songs = const [];

  @override
  void initState() {
    super.initState();
    ListeningHistory.instance.load().then((history) {
      if (!mounted) return;
      final current = widget.player.currentListen;
      _history = [...history, ?current];
      _generate();
    });
  }

  void _generate() => setState(() => _songs = widget.build(_history!));

  Future<void> _save() async {
    final name = await _askPlaylistName(
      context,
      initial: widget.title,
      action: 'Save',
    );
    if (name == null || name.isEmpty) return;
    await PlaylistStore.instance.replace(name, _songs);
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('Saved to My Playlists as $name')));
  }

  @override
  Widget build(BuildContext context) {
    if (_history == null) {
      return Scaffold(
        appBar: AppBar(title: Text(widget.title)),
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    if (_songs.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: Text(widget.title)),
        body: const _LibraryMessage(
          icon: Icons.auto_awesome_rounded,
          title: 'No songs here yet',
          message: 'Listen to some music and come back.',
        ),
      );
    }
    return SongCollectionPage(
      title: widget.title,
      subtitle: _trackCount(_songs.length),
      songs: _songs,
      player: widget.player,
      source: PlaySource.smart,
      actions: [
        IconButton(
          tooltip: 'Make a new one',
          onPressed: _generate,
          icon: const Icon(Icons.refresh_rounded),
        ),
        IconButton(
          tooltip: 'Save as playlist',
          onPressed: _save,
          icon: const Icon(Icons.playlist_add_rounded),
        ),
      ],
    );
  }
}
