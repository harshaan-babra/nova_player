import 'dart:async';
import 'dart:io' show HttpException;
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';

import 'package:flutter/rendering.dart';

import 'audiobooks.dart';
import 'backup.dart';
import 'bulk_download.dart';
import 'downloads.dart';
import 'duplicates.dart';
import 'duplicates_page.dart';
import 'advanced_eq.dart';
import 'equalizer_page.dart';
import 'fast_scroller.dart';
import 'group_by.dart';
import 'listening_history.dart';
import 'lyrics.dart';
import 'lyrics_editor_page.dart';
import 'lyrics_translation.dart';
import 'm3u.dart';
import 'app_icons.dart';
import 'music_library.dart';
import 'player_controller.dart';
import 'ratings.dart';
import 'playlists.dart';
import 'queue_mode.dart';
import 'replay_gain.dart';
import 'rule_playlist_editor.dart';
import 'rule_playlists.dart';
import 'search_bar_style.dart';
import 'look.dart';
import 'settings_store.dart';
import 'smart_playlists.dart';
import 'smart_shuffle.dart';
import 'song.dart';
import 'song_sort.dart';
import 'stats_page.dart';
import 'theme.dart';
import 'quality_scan.dart';
import 'quality_scan_page.dart';
import 'queues.dart';
import 'spectrum.dart';
import 'spectrum_page.dart';
import 'theme_editor_page.dart';
import 'translation_models_page.dart';
import 'waveform.dart';

part 'lyrics_panel.dart';
part 'now_playing_page.dart';
part 'playlists_page.dart';
part 'queue_sheet.dart';
part 'settings_page.dart';

class MusicHomePage extends StatefulWidget {
  const MusicHomePage({super.key, required this.themeController});

  final ThemeController themeController;

  @override
  State<MusicHomePage> createState() => _MusicHomePageState();
}

class _MusicHomePageState extends State<MusicHomePage>
    with _SongSelection<MusicHomePage> {
  final _library = MusicLibrary();
  final _player = PlayerController();
  final _settings = SettingsStore();
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  final _searchController = TextEditingController();
  final _scrollController = ScrollController();
  final _listKey = GlobalKey();
  List<Song> _songs = const [];

  /// Every song found, including ones hidden from [_songs].
  List<Song> _allSongs = const [];
  Set<String> _hidden = {};
  bool _loading = true;
  String? _error;
  String _query = '';
  GroupBy _groupBy = GroupBy.none;
  SearchBarStyle get _searchBarStyle => lookOptions.value.searchBar;
  SongSort _sort = SongSort.title;
  LevellingMode _levelling = LevellingMode.off;

  /// [_songs] in the chosen order; the library itself stays in title order.
  List<Song> _sortedSongs = const [];

  /// Plays per [Song.key], for sorting by most played.
  Map<String, int> _plays = const {};

  /// List position to return to when the search is cleared.
  double _beforeSearch = 0;

  /// Space the floating bar covers at the top of the list.
  static const _floatingInset = 72.0;

  /// How much of the list's bottom the floating mini player covers.
  static const _floatingMiniInset = 100.0;

  bool get _floatingMini =>
      lookOptions.value.miniPlayer == MiniPlayerStyle.floating &&
      _player.currentSong != null &&
      !selecting;

  // A banner would leave the list no room on a sideways phone with a keyboard.
  SearchBarStyle get _barStyle =>
      _searchBarStyle == SearchBarStyle.banner &&
          MediaQuery.orientationOf(context) == Orientation.landscape
      ? SearchBarStyle.floating
      : _searchBarStyle;

  Map<String, List<Song>> _groupsOf(List<Song> songs) =>
      groupSongs(songs, _groupBy.keyFor, keepOrder: _sort.ranks);

  /// Playback order matching the list on screen; cached so playAt keeps the
  /// same instance and does not reload the player on every tap.
  List<Song> _playOrder = const [];

  @override
  List<Song> get selectableSongs => groupRows(
    _visibleSongs,
    _groupBy,
    keepOrder: _sort.ranks,
  ).whereType<Song>().toList();

  @override
  PlayerController get selectionPlayer => _player;

  void _updatePlayOrder() {
    _sortedSongs = sortSongs(_songs, _sort, plays: _plays);
    _playOrder = _groupBy == GroupBy.none
        ? _sortedSongs
        : groupRows(
            _sortedSongs,
            _groupBy,
            keepOrder: _sort.ranks,
          ).whereType<Song>().toList();
  }

  List<Object> get _rows {
    final rows = groupRows(_visibleSongs, _groupBy, keepOrder: _sort.ranks);
    return lookOptions.value.listLayout == ListLayout.grid
        ? gridRows(rows, _gridColumns)
        : rows;
  }

  static const _gridColumns = 2;

  Future<void> _selectGroupBy(GroupBy group) async {
    setState(() {
      _groupBy = group;
      _updatePlayOrder();
    });
    if (_scrollController.hasClients) _scrollController.jumpTo(0);
    await _settings.saveGroupBy(group);
  }

  Future<void> _selectSort(SongSort sort) async {
    if (sort == SongSort.mostPlayed) _plays = await _loadPlays();
    if (!mounted) return;
    setState(() {
      _sort = sort;
      _updatePlayOrder();
    });
    if (_scrollController.hasClients) _scrollController.jumpTo(0);
    await _settings.saveSongSort(sort);
  }

  Future<Map<String, int>> _loadPlays() async {
    final plays = <String, int>{};
    for (final record in await ListeningHistory.instance.load()) {
      if (record.countsAsPlay) {
        plays[record.songKey] = (plays[record.songKey] ?? 0) + 1;
      }
    }
    return plays;
  }

  /// Results start from the top; clearing the search returns to the old place.
  void _search(String value) {
    final before = _query.trim();
    final after = value.trim();
    if (before.isEmpty && after.isNotEmpty && _scrollController.hasClients) {
      _beforeSearch = _scrollController.offset;
    }
    setState(() => _query = value);
    if (before == after) return;
    // After the frame: the list has to be laid out with its new length first.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) return;
      _scrollController.jumpTo(
        (after.isEmpty ? _beforeSearch : 0.0).clamp(
          0.0,
          _scrollController.position.maxScrollExtent,
        ),
      );
    });
  }

  List<Song> get _visibleSongs {
    final query = _query.trim();
    if (query.isEmpty) return _sortedSongs;
    return _sortedSongs
        .where((song) => searchMatches(song, query))
        .toList(growable: false);
  }

  @override
  void initState() {
    super.initState();
    MusicLibrary.libraryChanged.addListener(_reloadSongs);
    lookOptions.addListener(_lookChanged);
    // The floating mini player and back-to-top button move when a song
    // first loads or the player empties.
    _player.addListener(_songPresenceChanged);
    _initialize();
    // Later, so it never slows the start; errors only mean no backup this time.
    Future.delayed(
      const Duration(seconds: 20),
      () => runAutoBackup().catchError((Object _) => false),
    );
  }

  /// Reads the library again without the loading spinner, keeping the scroll.
  Future<void> _reloadSongs() async {
    try {
      _allSongs = await _library.loadSongs(quick: true);
      await _showSongs();
    } catch (_) {
      _showMessage('The music library could not be read.');
    }
  }

  Future<void> _initialize() async {
    // Before anything plays: a newer checkpoint would overwrite the leftover one.
    await ListeningHistory.instance.recoverPending();
    await _player.setQueueMode(await _settings.loadQueueMode());
    _levelling = await _settings.loadLevelling();
    final playback = await _settings.loadPlayback();
    await _player.setPlayback(
      speed: playback.speed,
      pitch: playback.pitch,
      skipSilence: playback.skipSilence,
    );
    await _player.setLevelling(_levelling);
    await _player.setSmartShuffle(await _settings.loadSmartShuffle());
    await _player.setEndlessPlay(await _settings.loadEndlessPlay());
    if (await _settings.loadBitPerfect()) await _player.setBitPerfect(true);
    _groupBy = await _settings.loadGroupBy();
    _sort = await _settings.loadSongSort();
    if (_sort == SongSort.mostPlayed) _plays = await _loadPlays();
    _hidden = await _settings.loadHidden();
    unawaited(restoreEqualizer(_player.equalizer, _player.player));
    await _loadLibrary(quick: true);
    unawaited(_checkFolders());
  }

  /// Walks the extra folders, which takes seconds, after the songs from their
  /// last scan are already on screen.
  Future<void> _checkFolders() async {
    try {
      if (_songs.isEmpty || (await _library.musicFolders()).isEmpty) return;
      final found = await _library.loadSongs();
      // Unchanged: leave the list and what is playing alone.
      if (sameFiles(found, _allSongs)) return;
      _allSongs = found;
      await _showSongs();
    } catch (_) {
      // The songs on screen stay; a refresh reports what is wrong.
    }
  }

  bool _sessionRestored = false;

  /// Brings back the queue, shuffle and the paused song from the last
  /// session, then keeps them saved.
  Future<void> _restoreSession() async {
    // Without a library nothing can be matched, and saving would wipe it.
    if (_songs.isEmpty || _sessionRestored) return;
    _sessionRestored = true;
    final byId = {for (final song in _allSongs) song.id: song};
    _player.shuffleEnabled = await _settings.loadShuffle();
    await QueueSet.instance.load();
    final queue = QueueSet.instance.current;
    // The active queue holds its own order; older sessions only the song.
    if (QueueSet.resolve(queue, _allSongs) case (:final songs, :final index)) {
      try {
        await _player.restore(
          songs,
          index,
          songs[index].id == queue.ids.elementAtOrNull(queue.index)
              ? Duration(milliseconds: queue.positionMs)
              : Duration.zero,
          play: false,
        );
      } catch (_) {
        // The file may be gone or unreadable; start fresh instead.
      }
      _startSessionSaving();
      return;
    }
    _player.restoreQueue([
      for (final id in await _settings.loadQueue()) ?byId[id],
    ]);
    final (id, position) = await _settings.loadNowPlaying();
    // shortcut: resumes within the whole library, not the album or playlist
    // it was played from; save that list too if it matters.
    if (byId[id] case final song?) {
      // A book resumes within its own chapters.
      final order = isAudiobook(song)
          ? booksIn(_allSongs)[bookOf(song)]!
          : _playOrder;
      final at = order.indexOf(song);
      try {
        // Since hidden as a duplicate: it has no place in the list.
        if (at >= 0) {
          await _player.playAt(
            at,
            order: order,
            position: position,
            autoplay: false,
          );
        }
      } catch (_) {
        // The file may be gone or unreadable; start fresh instead.
      }
    }
    _startSessionSaving();
  }

  void _startSessionSaving() {
    _player.addListener(_saveSession);
    _positionSaver = Timer.periodic(const Duration(seconds: 10), (_) {
      if (_player.player.playing) _savePosition();
    });
  }

  String? _savedQueue;
  String? _savedState;
  Timer? _positionSaver;

  void _saveSession() {
    final ids = [for (final song in _player.upcomingQueue) song.id];
    final key = ids.join('\n');
    if (key != _savedQueue) {
      _savedQueue = key;
      _settings.saveQueue(ids);
    }
    final state =
        '${_player.currentSong?.id}/${_player.player.playing}/'
        '${_player.shuffleEnabled}';
    // The queue's song list changes with the song or what is queued.
    if (state != _savedState || key != _savedQueueList) {
      _savedQueueList = key;
      QueueSet.instance.saveActive(_player);
    }
    // A pause reports where it stopped only after the pause itself.
    final pausedAt = _player.player.playing ? null : _player.player.position;
    if (state == _savedState && pausedAt == _savedPausedAt) return;
    _savedState = state;
    _savedPausedAt = pausedAt;
    _settings.saveShuffle(_player.shuffleEnabled);
    _savePosition();
  }

  String? _savedQueueList;
  Duration? _savedPausedAt;

  void _savePosition() {
    QueueSet.instance.saveActive(_player);
    if (_player.currentSong case final song?) {
      _settings.saveNowPlaying(song.id, _player.player.position);
      if (isAudiobook(song)) {
        Bookmarks.instance.save(song, _player.player.position);
      }
    }
  }

  Future<void> _loadLibrary({bool quick = false}) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      _allSongs = await _library.loadSongs(quick: quick);
      final songs = _shownSongs();
      await _player.setSongs(songs);
      if (!mounted) return;
      setState(() {
        _songs = songs;
        _updatePlayOrder();
      });
    } on PlatformException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.code == 'PERMISSION_DENIED'
            ? 'Nova Player needs audio access to find music on your phone and memory card.'
            : 'The music library could not be read.';
      });
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'The music library could not be read.');
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
    // Here, so it also happens when the first load failed and was retried.
    await _restoreSession();
  }

  /// What [_hidden] holds for [song]; CUE tracks share their file's URI.
  static String _hideKey(Song song) =>
      song.cueTrack > 0 ? '${song.uri}#${song.cueTrack}' : '${song.uri}';

  /// The music library: hidden duplicates and audiobooks left out.
  List<Song> _shownSongs() => [
    for (final song in _allSongs)
      if (!_hidden.contains(_hideKey(song)) && !isAudiobook(song)) song,
  ];

  Future<void> _setHidden(List<Song> copies, bool hidden) async {
    final keys = copies.map(_hideKey);
    hidden ? _hidden.addAll(keys) : _hidden.removeAll(keys);
    await _settings.saveHidden(_hidden);
    await _showSongs();
  }

  Future<void> _showSongs() async {
    final songs = _shownSongs();
    await _player.setSongs(songs);
    if (!mounted) return;
    setState(() {
      _songs = songs;
      _updatePlayOrder();
    });
  }

  void _openDuplicates() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => DuplicatesPage(
          groups: findDuplicates(_allSongs),
          isHidden: (song) => _hidden.contains(_hideKey(song)),
          onHide: _setHidden,
          loadPlays: _loadPlays,
        ),
      ),
    );
  }

  Future<void> _play(Song song) async {
    try {
      await _player.playAt(
        _playOrder.indexOf(song),
        order: _playOrder,
        source: PlaySource.library,
      );
      if (mounted) _openNowPlaying();
    } on PlayerException catch (error) {
      _showMessage('Could not play ${song.format}: ${error.message}');
    } catch (_) {
      _showMessage('This audio file could not be played.');
    }
  }

  Future<void> _addToQueue(Song song) async {
    final wasIdle = _player.currentSong == null;
    try {
      await _player.addToQueue(song);
      _showMessage(
        wasIdle ? 'Playing ${song.title}' : 'Added ${song.title} to queue',
      );
    } catch (_) {
      _showMessage('Could not update the queue.');
    }
  }

  void _openSettings() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SettingsPage(
          initialMode: _player.queueMode,
          themeController: widget.themeController,
          onModeChanged: (mode) async {
            await _settings.saveQueueMode(mode);
            await _player.setQueueMode(mode);
          },
          initialLevelling: _levelling,
          onLevellingChanged: (mode) async {
            _levelling = mode;
            await _settings.saveLevelling(mode);
            await _player.setLevelling(mode);
          },
          player: _player,
          onBitPerfectChanged: (on) async {
            await _settings.saveBitPerfect(on);
            await _player.setBitPerfect(on);
          },
          initialEndless: _player.endlessPlay,
          onEndlessChanged: (on) async {
            await _settings.saveEndlessPlay(on);
            await _player.setEndlessPlay(on);
          },
          initialSmartShuffle: _player.smartShuffle,
          onSmartShuffleChanged: (shuffle) async {
            await _settings.saveSmartShuffle(shuffle);
            await _player.setSmartShuffle(shuffle);
          },
          onReload: _loadLibrary,
          onFindDuplicates: _openDuplicates,
          equalizer: _player.equalizer,
          songCount: () => _songs.length,
        ),
      ),
    );
  }

  void _lookChanged() => setState(() {});

  bool _hadSong = false;

  void _songPresenceChanged() {
    final hasSong = _player.currentSong != null;
    if (hasSong != _hadSong && mounted) setState(() => _hadSong = hasSong);
  }

  void _openLibraryPage(Widget page) {
    Navigator.pop(context);
    WidgetsBinding.instance.addPostFrameCallback(
      (_) =>
          Navigator.of(context)
              .push(MaterialPageRoute<void>(builder: (_) => page)),
    );
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _openNowPlaying() async {
    final opened = _player.currentSong?.id;
    if (opened == null) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => NowPlayingPage(controller: _player),
      ),
    );
    if (mounted && _player.currentSong?.id != opened) _revealCurrentSong();
  }

  /// Brings the playing song on screen, unless it already is; false when it
  /// is not in the list shown (a search or filter left it out).
  bool _revealCurrentSong({bool animate = false}) {
    final list = _listKey.currentContext?.findRenderObject();
    final id = _player.currentSong?.id;
    final index = _rows.indexWhere(
      (row) =>
          row is Song && row.id == id ||
          row is List<Song> && row.any((song) => song.id == id),
    );
    if (index < 0) return false;
    if (list is! RenderSliverFixedExtentBoxAdaptor ||
        !_scrollController.hasClients) {
      return true;
    }
    final rowHeight = list.itemExtent!;
    final top = list.constraints.precedingScrollExtent + index * rowHeight;
    final position = _scrollController.position;
    final viewport = position.viewportDimension;
    final covered = _barStyle == SearchBarStyle.floating ? _floatingInset : 0.0;
    final coveredBelow = _floatingMini ? _floatingMiniInset : 0.0;
    if (top >= position.pixels + covered &&
        top + rowHeight <= position.pixels + viewport - coveredBelow) {
      return true;
    }
    final target = (top - (viewport - rowHeight) / 2).clamp(
      0.0,
      position.maxScrollExtent,
    );
    if (animate) {
      _scrollController.animateTo(
        target,
        duration: const Duration(milliseconds: 450),
        curve: Curves.easeOutCubic,
      );
    } else {
      _scrollController.jumpTo(target);
    }
    return true;
  }

  @override
  void dispose() {
    MusicLibrary.libraryChanged.removeListener(_reloadSongs);
    lookOptions.removeListener(_lookChanged);
    _player.removeListener(_songPresenceChanged);
    _positionSaver?.cancel();
    _searchController.dispose();
    _scrollController.dispose();
    _player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return selectionScope(_buildScaffold());
  }

  Widget _searchField(InputDecoration decoration) => TextField(
    controller: _searchController,
    onChanged: _search,
    textInputAction: TextInputAction.search,
    // Centred, so the text stays put when the clear button appears.
    textAlignVertical: TextAlignVertical.center,
    // Focus left here returns after any page or sheet closes, scrolling the
    // list to the top.
    onTapOutside: (_) => FocusManager.instance.primaryFocus?.unfocus(),
    decoration: decoration.copyWith(
      // A fixed slot, so showing the clear button doesn't resize the field.
      suffixIconConstraints: const BoxConstraints.tightFor(
        width: 44,
        height: 44,
      ),
      suffixIcon: _query.isEmpty
          ? null
          : IconButton(
              tooltip: 'Clear search',
              iconSize: 20,
              onPressed: () {
                _searchController.clear();
                _search('');
              },
              icon: const Icon(Icons.close_rounded),
            ),
    ),
  );

  Widget _groupByMenu(Widget child) => PopupMenuButton<GroupBy>(
    tooltip: 'Group by',
    initialValue: _groupBy,
    onSelected: _selectGroupBy,
    itemBuilder: (context) => [
      for (final group in GroupBy.values)
        CheckedPopupMenuItem(
          value: group,
          checked: group == _groupBy,
          child: Text(group.label),
        ),
    ],
    child: child,
  );

  Widget _sortMenu(Widget child) => PopupMenuButton<SongSort>(
    tooltip: 'Sort by',
    initialValue: _sort,
    onSelected: _selectSort,
    itemBuilder: (context) => [
      for (final sort in SongSort.values)
        CheckedPopupMenuItem(
          value: sort,
          checked: sort == _sort,
          child: Text(sort.label),
        ),
    ],
    child: child,
  );

  /// A menu's label in the header; shrinks so two fit on a narrow phone.
  Widget _menuLabel(IconData icon, String label) => Padding(
    padding: const EdgeInsets.all(8),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 18),
        const SizedBox(width: 8),
        Flexible(child: Text(label, overflow: TextOverflow.ellipsis)),
        const Icon(Icons.arrow_drop_down_rounded),
      ],
    ),
  );

  /// Nova, search and Group by, for the banner and the scrolling style.
  List<Widget> _headerRows() => [
    Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: _Header(
        songCount: _songs.length,
        onMenu: () => _scaffoldKey.currentState?.openDrawer(),
      ),
    ),
    Padding(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 4),
      child: ThemedPart(
        ThemePart.searchBar,
        child: _searchField(
          InputDecoration(
            hintText: 'Search songs, artists, albums',
            prefixIcon: const Icon(Icons.search_rounded),
            // Filled only when the theme gives the search bar its own color.
            filled:
                ThemedPart.styleOf(context, ThemePart.searchBar)?.color != null,
            border: const OutlineInputBorder(borderRadius: BorderRadius.zero),
          ),
        ),
      ),
    ),
    if (lookOptions.value.has(LookExtra.libraryTabs)) _libraryTabs(),
    Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        children: [
          Flexible(
            child: _groupByMenu(
              _menuLabel(Icons.segment_rounded, 'Group by: ${_groupBy.label}'),
            ),
          ),
          Flexible(
            child: _sortMenu(
              _menuLabel(Icons.sort_rounded, 'Sort: ${_sort.label}'),
            ),
          ),
        ],
      ),
    ),
  ];

  /// Shortcuts to the drawer's library pages, as a row of tabs.
  Widget _libraryTabs() {
    void open(Widget page) =>
        Navigator.of(context)
            .push(MaterialPageRoute<void>(builder: (_) => page));
    return SizedBox(
      height: 48,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
        children: [
          for (final (label, page) in <(String, Widget Function())>[
            ('Albums', () => AlbumsPage(songs: _songs, player: _player)),
            ('Artists', () => ArtistsPage(songs: _songs, player: _player)),
            ('Folders', () => FoldersPage(songs: _songs, player: _player)),
            ('Playlists', () => PlaylistsPage(player: _player)),
            ('Smart', () => SmartPlaylistsPage(player: _player)),
            ('Stats', () => StatsPage(player: _player, library: _songs)),
          ])
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ActionChip(
                label: Text(label),
                onPressed: () => open(page()),
              ),
            ),
        ],
      ),
    );
  }

  Widget _floatingBar() => ThemedPart(
    ThemePart.searchBar,
    child: Builder(builder: _floatingBarMaterial),
  );

  Widget _floatingBarMaterial(BuildContext context) => Material(
    elevation: 4,
    color: Theme.of(context).colorScheme.surfaceContainerHigh,
    borderRadius: BorderRadius.circular(16),
    child: SizedBox(
      height: 56,
      child: Row(
        children: [
          IconButton(
            onPressed: () => _scaffoldKey.currentState?.openDrawer(),
            tooltip: 'Open navigation',
            icon: const Icon(Icons.menu_rounded),
          ),
          Expanded(
            child: _searchField(
              const InputDecoration(
                hintText: 'Search songs, artists, albums',
                filled: false,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                contentPadding: EdgeInsets.symmetric(horizontal: 4),
                isDense: true,
              ),
            ),
          ),
          _groupByMenu(
            const Padding(
              padding: EdgeInsets.all(12),
              child: Icon(Icons.segment_rounded),
            ),
          ),
          _sortMenu(
            const Padding(
              padding: EdgeInsets.all(12),
              child: Icon(Icons.sort_rounded),
            ),
          ),
        ],
      ),
    ),
  );

  Widget _buildScaffold() {
    final style = _barStyle;
    return Scaffold(
      key: _scaffoldKey,
      drawer: ThemedPart(
        ThemePart.drawer,
        child: NovaDrawer(
          onTracks: () => Navigator.pop(context),
          onAlbums: () =>
              _openLibraryPage(AlbumsPage(songs: _songs, player: _player)),
          onArtists: () =>
              _openLibraryPage(ArtistsPage(songs: _songs, player: _player)),
          onFolders: () =>
              _openLibraryPage(FoldersPage(songs: _songs, player: _player)),
          onPlaylists: () => _openLibraryPage(PlaylistsPage(player: _player)),
          onSmartPlaylists: () =>
              _openLibraryPage(SmartPlaylistsPage(player: _player)),
          onStats: () =>
              _openLibraryPage(StatsPage(player: _player, library: _songs)),
          onAudiobooks: () => _openLibraryPage(
            AudiobooksPage(songs: _allSongs, player: _player),
          ),
          onQueue: () {
            Navigator.pop(context);
            WidgetsBinding.instance.addPostFrameCallback(
              (_) => showQueueSheet(context, _player),
            );
          },
          onSettings: () {
            Navigator.pop(context);
            WidgetsBinding.instance.addPostFrameCallback(
              (_) => _openSettings(),
            );
          },
        ),
      ),
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            if (style == SearchBarStyle.banner) ...[
              ..._headerRows(),
              const Divider(height: 1),
            ],
            Expanded(
              child: Stack(
                children: [
                  FastScroller(
                    controller: _scrollController,
                    bottomInset: _floatingMini ? _floatingMiniInset : 0,
                    labelAt: (fraction) {
                      final rows = _rows;
                      if (rows.isEmpty) return null;
                      final picked =
                          rows[(fraction * (rows.length - 1)).round()];
                      final row = picked is List<Song> ? picked.first : picked;
                      return switch (row) {
                        final String group => group,
                        final AlbumHeading album => album.artist,
                        final Song song when _groupBy != GroupBy.none =>
                          _groupBy.keyFor(song),
                        final Song song => _sort.scrollLabel(song, _plays),
                        _ => null,
                      };
                    },
                    child: RefreshIndicator(
                      edgeOffset: style == SearchBarStyle.floating
                          ? _floatingInset
                          : 0,
                      onRefresh: _loadLibrary,
                      child: CustomScrollView(
                        controller: _scrollController,
                        physics: const AlwaysScrollableScrollPhysics(),
                        slivers: [
                          if (style == SearchBarStyle.scrolls)
                            for (final row in _headerRows())
                              SliverToBoxAdapter(child: row),
                          if (style == SearchBarStyle.floating)
                            const SliverToBoxAdapter(
                              child: SizedBox(height: _floatingInset),
                            ),
                          ..._buildLibrarySlivers(),
                          // Not under a message, which would then scroll.
                          if (_error == null && _visibleSongs.isNotEmpty)
                            const SliverToBoxAdapter(
                              child: SizedBox(height: 112),
                            ),
                        ],
                      ),
                    ),
                  ),
                  // Left of the scroll bar so the two never overlap.
                  Positioned(
                    right: 56,
                    bottom: _floatingMini ? _floatingMiniInset : 16,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _BackToTopButton(controller: _scrollController),
                        const SizedBox(height: 12),
                        ListenableBuilder(
                          listenable: _player,
                          builder: (context, _) => _player.currentSong == null
                              ? const SizedBox.shrink()
                              : FloatingActionButton.small(
                                  heroTag: 'go-to-playing',
                                  tooltip: 'Go to the playing song',
                                  onPressed: () {
                                    if (!_revealCurrentSong(animate: true)) {
                                      _showMessage(
                                        'The playing song is not in this list.',
                                      );
                                    }
                                  },
                                  child: const Icon(Icons.my_location_rounded),
                                ),
                        ),
                      ],
                    ),
                  ),
                  if (_floatingMini)
                    Positioned(
                      left: 12,
                      right: 12,
                      bottom: 12,
                      // Rebuilds on play/pause and song changes, like the docked bar.
                      child: AnimatedBuilder(
                        animation: _player,
                        builder: (context, _) => MiniPlayer(
                          controller: _player,
                          onTap: _openNowPlaying,
                          floating: true,
                        ),
                      ),
                    ),
                  // Stops short of the right edge to leave the scroll bar free.
                  if (style == SearchBarStyle.floating)
                    Positioned(
                      top: 8,
                      left: 12,
                      right: 44,
                      child: _floatingBar(),
                    ),
                ],
              ),
            ),
            if (selecting)
              selectionBar()
            else if (!_floatingMini)
              AnimatedBuilder(
                animation: _player,
                builder: (context, _) => _player.currentSong == null
                    ? const SizedBox.shrink()
                    : MiniPlayer(controller: _player, onTap: _openNowPlaying),
              ),
          ],
        ),
      ),
    );
  }

  List<Widget> _buildLibrarySlivers() {
    // A reload keeps the list up: swapping it for a spinner loses the scroll.
    if (_loading && _songs.isEmpty) {
      return const [
        SliverFillRemaining(
          hasScrollBody: false,
          child: Center(child: CircularProgressIndicator()),
        ),
      ];
    }
    if (_error != null) {
      return [
        SliverFillRemaining(
          hasScrollBody: false,
          child: _LibraryMessage(
            icon: Icons.library_music_rounded,
            title: 'Let Nova find your music',
            message: _error!,
            actionLabel: 'Try again',
            onAction: _loadLibrary,
          ),
        ),
      ];
    }
    if (_songs.isEmpty) {
      return [
        SliverFillRemaining(
          hasScrollBody: false,
          child: _LibraryMessage(
            icon: Icons.sd_storage_rounded,
            title: 'No music found',
            message: Theme.of(context).platform == TargetPlatform.iOS
                ? 'Copy audio files into Nova Player with Finder or the '
                      'Files app, then refresh.'
                : 'Add audio files to your phone or memory card, then refresh.',
            actionLabel: 'Refresh',
            onAction: _loadLibrary,
          ),
        ),
      ];
    }
    if (_visibleSongs.isEmpty) {
      return const [
        SliverFillRemaining(
          hasScrollBody: false,
          child: _LibraryMessage(
            icon: Icons.search_off_rounded,
            title: 'No matches',
            message: 'Try a different title, artist, or album.',
          ),
        ),
      ];
    }
    final rows = _rows;
    final groupSizes = _groupBy == GroupBy.none
        ? const <String, int>{}
        : {
            for (final entry in _groupsOf(_visibleSongs).entries)
              entry.key: entry.value.length,
          };
    return [
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        // Fixed row height lets fast-scroll jumps skip straight to an offset;
        // a plain SliverList lays out every row in between, which hung the app.
        sliver: SliverPrototypeExtentList.builder(
          key: _listKey,
          prototypeItem: lookOptions.value.listLayout == ListLayout.grid
              ? _SongGridRow(
                  songs: [_visibleSongs.first],
                  columns: _gridColumns,
                  activeId: null,
                  selectedIds: null,
                  onTap: (_) {},
                  onLongPress: (_) {},
                )
              : SongTile(
                  song: _visibleSongs.first,
                  active: false,
                  onTap: () {},
                  onQueue: () {},
                ),
          itemCount: rows.length,
          itemBuilder: (context, index) {
            final row = rows[index];
            if (row is String) {
              return Align(
                alignment: Alignment.bottomLeft,
                child: _GroupHeader(title: row, count: groupSizes[row] ?? 0),
              );
            }
            if (row is AlbumHeading) {
              return Align(
                alignment: Alignment.bottomLeft,
                child: _GroupHeader(
                  title: row.album,
                  count: row.count,
                  album: true,
                ),
              );
            }
            if (row is List<Song>) {
              return ListenableBuilder(
                listenable: _player,
                builder: (context, _) => _SongGridRow(
                  songs: row,
                  columns: _gridColumns,
                  activeId: _player.currentSong?.id,
                  selectedIds: selecting ? selectedIds : null,
                  onTap: (song) =>
                      selecting ? toggleSelected(song) : _play(song),
                  onLongPress: toggleSelected,
                  menuItems: (song) => songMenuItems(
                    onPlayNext: () => _playNextOne(song),
                    onQueue: () => _addToQueue(song),
                    onOtherQueue: () =>
                        _showAddToQueues(context, [song], _player, _notify),
                    onPlaylist: () => showAddToPlaylist(context, [song]),
                    onTrash: () => _trash([song], _player.library, _notify),
                    onActions: () =>
                        showSongActions(context, song: song, player: _player),
                  ),
                ),
              );
            }
            final song = row as Song;
            // Follows the playing song, which changes without this page.
            return ListenableBuilder(
              listenable: _player,
              builder: (context, _) => SongTile(
                song: song,
                active: _player.currentSong?.id == song.id,
                selected: selecting ? selectedIds.contains(song.id) : null,
                onTap: () => selecting ? toggleSelected(song) : _play(song),
                onQueue: () => _addToQueue(song),
                onLongPress: () => toggleSelected(song),
                onActions: () =>
                    showSongActions(context, song: song, player: _player),
                onPlayNext: () => _playNextOne(song),
                onOtherQueue: () =>
                    _showAddToQueues(context, [song], _player, _notify),
                onPlaylist: () => showAddToPlaylist(context, [song]),
                onTrash: () => _trash([song], _player.library, _notify),
              ),
            );
          },
        ),
      ),
    ];
  }
}

/// Appears once the list is scrolled away from the top; taps scroll back up.
class _BackToTopButton extends StatelessWidget {
  const _BackToTopButton({required this.controller});

  final ScrollController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final visible = controller.hasClients && controller.offset > 800;
        return AnimatedScale(
          scale: visible ? 1 : 0,
          duration: const Duration(milliseconds: 200),
          child: FloatingActionButton.small(
            heroTag: 'back-to-top',
            tooltip: 'Back to top',
            onPressed: visible
                ? () => controller.animateTo(
                    0,
                    duration: const Duration(milliseconds: 450),
                    curve: Curves.easeOutCubic,
                  )
                : null,
            child: const Icon(Icons.arrow_upward_rounded),
          ),
        );
      },
    );
  }
}

class _GroupHeader extends StatelessWidget {
  const _GroupHeader({
    required this.title,
    required this.count,
    this.album = false,
  });

  final String title;
  final int count;

  /// Album heading inside an artist group: indented and quieter.
  final bool album;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(album ? 20 : 8, album ? 16 : 24, 40, 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: album
                  ? theme.textTheme.titleSmall?.copyWith(
                      color: theme.colorScheme.onSurface,
                      fontWeight: FontWeight.w700,
                    )
                  : theme.textTheme.titleMedium?.copyWith(
                      color: theme.colorScheme.primary,
                      fontWeight: FontWeight.w800,
                    ),
            ),
          ),
          Text(
            '$count',
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.songCount, required this.onMenu});

  final int songCount;
  final VoidCallback onMenu;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        IconButton(
          onPressed: onMenu,
          tooltip: 'Open navigation',
          icon: const Icon(Icons.menu_rounded),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'NOVA',
                style: Theme.of(context).textTheme.titleLarge
                    ?.copyWith(fontWeight: FontWeight.w500, letterSpacing: 5),
              ),
              const SizedBox(height: 4),
              Text(
                '$songCount LOCAL TRACKS',
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                  letterSpacing: 1.4,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// A song's ⋮ menu: an item for each action given, in this order.
List<PopupMenuEntry<void>> songMenuItems({
  VoidCallback? onPlayNext,
  VoidCallback? onQueue,
  VoidCallback? onOtherQueue,
  VoidCallback? onPlaylist,
  VoidCallback? onTrash,
  VoidCallback? onActions,
}) => [
  for (final (action, icon, label) in [
    (onPlayNext, Icons.playlist_play_rounded, 'Play next'),
    (onQueue, Icons.queue_music_rounded, 'Add to queue'),
    (onOtherQueue, Icons.add_to_queue_rounded, 'Add to another queue'),
    (onPlaylist, Icons.playlist_add_rounded, 'Add to playlist'),
    (onTrash, Icons.delete_outline_rounded, 'Move to trash'),
    (onActions, Icons.more_horiz_rounded, 'More'),
  ])
    if (action != null)
      // onTap, not onSelected: a void item's null value counts as a cancel.
      PopupMenuItem<void>(
        onTap: action,
        child: ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(icon),
          title: Text(label),
        ),
      ),
];

class SongTile extends StatelessWidget {
  const SongTile({
    super.key,
    required this.song,
    required this.active,
    required this.onTap,
    required this.onQueue,
    this.onLongPress,
    this.onActions,
    this.onPlayNext,
    this.onPlaylist,
    this.onOtherQueue,
    this.onTrash,
    this.selected,
  });

  final Song song;
  final bool active;
  final VoidCallback onTap;
  final VoidCallback onQueue;
  final VoidCallback? onLongPress;

  /// Adds "More" to the menu, for lists where long-press selects instead.
  final VoidCallback? onActions;

  /// Each adds its item to the menu when set.
  final VoidCallback? onPlayNext;
  final VoidCallback? onPlaylist;
  final VoidCallback? onOtherQueue;
  final VoidCallback? onTrash;

  /// Whether the song is ticked; null when the list is not selecting.
  final bool? selected;

  @override
  Widget build(BuildContext context) =>
      ThemedPart(ThemePart.songList, child: Builder(builder: _build));

  Widget _build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    // Grid applies to the main list only; elsewhere its songs show as rows.
    final layout = lookOptions.value.listLayout;
    final small = layout == ListLayout.compact || layout == ListLayout.textOnly;
    final artSize = layout == ListLayout.compact ? 36.0 : 44.0;
    Widget swipeBackground(Alignment alignment) => ColoredBox(
      color: colors.primary,
      child: Align(
        alignment: alignment,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.queue_music_rounded, color: colors.onPrimary),
              const SizedBox(width: 8),
              Text(
                'Add to queue',
                style: TextStyle(
                  color: colors.onPrimary,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    // Swipe either way to queue; returning false snaps the tile back into place.
    return Dismissible(
      key: ValueKey('queue-swipe-${song.id}'),
      direction: selected == null
          ? DismissDirection.horizontal
          : DismissDirection.none,
      dismissThresholds: const {
        DismissDirection.startToEnd: 0.25,
        DismissDirection.endToStart: 0.25,
      },
      confirmDismiss: (_) async {
        HapticFeedback.mediumImpact();
        onQueue();
        return false;
      },
      background: swipeBackground(Alignment.centerLeft),
      secondaryBackground: swipeBackground(Alignment.centerRight),
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: colors.outlineVariant.withValues(alpha: 0.5),
            ),
          ),
        ),
        child: ListTile(
          onTap: onTap,
          onLongPress: onLongPress,
          selected: selected ?? false,
          selectedTileColor: colors.primary.withValues(alpha: 0.12),
          // The playing song stands out: tinted row, bold title, marked art.
          tileColor: active ? colors.primary.withValues(alpha: 0.10) : null,
          minTileHeight: small ? 56 : 72,
          dense: small,
          contentPadding: const EdgeInsets.symmetric(horizontal: 8),
          leading: selected == true
              ? SizedBox.square(
                  dimension: artSize,
                  child: Icon(
                    Icons.check_circle_rounded,
                    color: colors.primary,
                  ),
                )
              : layout == ListLayout.textOnly
              ? (active
                    ? Icon(
                        Icons.graphic_eq_rounded,
                        color: colors.primary,
                        semanticLabel: 'Now playing',
                      )
                    : null)
              : NovaArtwork(song: song, size: artSize, playing: active),
          title: Text(
            song.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontWeight: active ? FontWeight.w700 : FontWeight.w500,
              color: active ? colors.primary : null,
            ),
          ),
          subtitle: Text(
            '${song.artist} / ${song.album}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    song.format,
                    style: TextStyle(
                      color: colors.onSurfaceVariant,
                      fontSize: 10,
                      letterSpacing: 1,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    song.durationLabel,
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                ],
              ),
              PopupMenuButton<void>(
                tooltip: 'Song actions',
                // onTap, not onSelected: a void item's null value counts as a cancel.
                itemBuilder: (_) => songMenuItems(
                  onPlayNext: onPlayNext,
                  onQueue: onQueue,
                  onOtherQueue: onOtherQueue,
                  onPlaylist: onPlaylist,
                  onTrash: onTrash,
                  onActions: onActions,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// An album, artist, folder or playlist as a row sized like [SongTile].
class _CollectionTile extends StatelessWidget {
  const _CollectionTile({
    required this.song,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.onLongPress,
    this.trailing,
  });

  /// Whose artwork to show; null when the collection is empty.
  final Song? song;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final layout = lookOptions.value.listLayout;
    final small = layout == ListLayout.compact || layout == ListLayout.textOnly;
    final artSize = layout == ListLayout.compact ? 36.0 : 44.0;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            color: Theme.of(context).colorScheme.outlineVariant
                .withValues(alpha: 0.5),
          ),
        ),
      ),
      child: ListTile(
        onTap: onTap,
        onLongPress: onLongPress,
        minTileHeight: small ? 56 : 72,
        dense: small,
        // Keeps long names clear of the scroll bar.
        contentPadding: const EdgeInsets.only(left: 8, right: 16),
        leading: layout == ListLayout.textOnly
            ? null
            : song == null
            ? SizedBox.square(
                dimension: artSize,
                child: const Icon(Icons.queue_music_rounded),
              )
            : NovaArtwork(song: song!, size: artSize),
        title: Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w500),
        ),
        subtitle: Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
        trailing: trailing,
      ),
    );
  }
}

/// Artwork [child] cut to [shape]; square art keeps its thin outline.
Widget _shaped(ArtShape shape, double size, ColorScheme colors, Widget child) {
  final box = Container(
    width: size,
    height: size,
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(
      color: colors.surfaceContainer,
      border: shape == ArtShape.square
          ? Border.all(color: colors.outlineVariant)
          : null,
    ),
    child: child,
  );
  return shape == ArtShape.square
      ? box
      : ClipPath(clipper: ArtShapeClipper(shape), child: box);
}

/// One row of the main page's grid: album-art cards, [columns] across.
class _SongGridRow extends StatelessWidget {
  const _SongGridRow({
    required this.songs,
    required this.columns,
    required this.activeId,
    required this.selectedIds,
    required this.onTap,
    required this.onLongPress,
    this.menuItems,
  });

  final List<Song> songs;
  final int columns;

  /// A card's ⋮ menu; no button when null (the size prototype).
  final List<PopupMenuEntry<void>> Function(Song song)? menuItems;
  final String? activeId;

  /// Ticked songs; null when the list is not selecting.
  final Set<String>? selectedIds;
  final void Function(Song song) onTap;
  final void Function(Song song) onLongPress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < columns; i++) ...[
            if (i > 0) const SizedBox(width: 12),
            Expanded(
              child: i >= songs.length
                  ? const SizedBox.shrink()
                  : InkWell(
                      onTap: () => onTap(songs[i]),
                      onLongPress: () => onLongPress(songs[i]),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          LayoutBuilder(
                            builder: (context, box) => Stack(
                              children: [
                                NovaArtwork(
                                  song: songs[i],
                                  size: box.maxWidth,
                                  playing: songs[i].id == activeId,
                                ),
                                if (selectedIds?.contains(songs[i].id) ?? false)
                                  Positioned(
                                    top: 8,
                                    right: 8,
                                    child: Icon(
                                      Icons.check_circle_rounded,
                                      color: colors.primary,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      songs[i].title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.bodyMedium
                                          ?.copyWith(
                                            fontWeight: FontWeight.w500,
                                            color: songs[i].id == activeId
                                                ? colors.primary
                                                : null,
                                          ),
                                    ),
                                    Text(
                                      songs[i].artist,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(
                                            color: colors.onSurfaceVariant,
                                          ),
                                    ),
                                  ],
                                ),
                              ),
                              if (menuItems case final items?)
                                PopupMenuButton<void>(
                                  tooltip: 'Song actions',
                                  itemBuilder: (_) => items(songs[i]),
                                )
                              // Same height as the button, so the prototype
                              // row measures what the real rows need.
                              else
                                const SizedBox(height: 48),
                            ],
                          ),
                        ],
                      ),
                    ),
            ),
          ],
        ],
      ),
    );
  }
}

class NovaArtwork extends StatelessWidget {
  const NovaArtwork({
    super.key,
    required this.song,
    required this.size,
    this.playing = false,
  });

  final Song song;
  final double size;

  /// Marks the art as the song now playing, with a dimmed overlay and icon.
  final bool playing;

  @override
  Widget build(BuildContext context) {
    final art = _art(context);
    if (!playing) return art;
    return Stack(
      children: [
        art,
        ClipPath(
          clipper: ArtShapeClipper(lookOptions.value.artShape),
          child: Container(
            width: size,
            height: size,
            color: Colors.black54,
            child: Icon(
              Icons.graphic_eq_rounded,
              color: Colors.white,
              size: size * 0.5,
              semanticLabel: 'Now playing',
            ),
          ),
        ),
      ],
    );
  }

  Widget _art(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final pixels = (size * MediaQuery.devicePixelRatioOf(context)).round();
    return ExcludeSemantics(
      child: ValueListenableBuilder(
        valueListenable: MusicLibrary.artworkChanged,
        builder: (context, _, _) => FutureBuilder<Uint8List?>(
          future: MusicLibrary().loadThumbnail(song, pixels),
          builder: (context, snapshot) {
            final bytes = snapshot.data;
            return _shaped(
              lookOptions.value.artShape,
              size,
              colors,
              bytes == null
                  ? Icon(
                      Icons.music_note_outlined,
                      color: colors.onSurfaceVariant,
                      size: size * 0.42,
                    )
                  : Image.memory(
                      bytes,
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                      cacheWidth: pixels,
                    ),
            );
          },
        ),
      ),
    );
  }
}

class _LibraryMessage extends StatelessWidget {
  const _LibraryMessage({
    required this.icon,
    required this.title,
    required this.message,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
  final String title;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 54, color: Theme.of(context).colorScheme.primary),
          const SizedBox(height: 18),
          Text(
            title,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleLarge
                ?.copyWith(fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 8),
          Text(
            message,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          if (onAction != null) ...[
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: onAction,
              icon: const Icon(Icons.refresh_rounded),
              label: Text(actionLabel!),
            ),
          ],
        ],
      ),
    );
  }
}

class NovaDrawer extends StatelessWidget {
  const NovaDrawer({
    super.key,
    required this.onTracks,
    required this.onAlbums,
    required this.onArtists,
    required this.onFolders,
    required this.onPlaylists,
    required this.onSmartPlaylists,
    required this.onStats,
    required this.onAudiobooks,
    required this.onQueue,
    required this.onSettings,
  });

  final VoidCallback onTracks;
  final VoidCallback onAlbums;
  final VoidCallback onArtists;
  final VoidCallback onFolders;
  final VoidCallback onPlaylists;
  final VoidCallback onSmartPlaylists;
  final VoidCallback onStats;
  final VoidCallback onAudiobooks;
  final VoidCallback onQueue;
  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context) {
    return Drawer(
      shape: const RoundedRectangleBorder(),
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 28, 24, 32),
              child: const Align(
                alignment: Alignment.centerLeft,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'NOVA',
                      style: TextStyle(fontSize: 22, letterSpacing: 5),
                    ),
                    SizedBox(height: 6),
                    Text(
                      'LOCAL MUSIC PLAYER',
                      style: TextStyle(fontSize: 10, letterSpacing: 1.6),
                    ),
                  ],
                ),
              ),
            ),
            _DrawerItem(
              icon: Icons.music_note_rounded,
              label: 'My Tracks',
              onTap: onTracks,
            ),
            _DrawerItem(
              icon: Icons.album_rounded,
              label: 'Albums',
              onTap: onAlbums,
            ),
            _DrawerItem(
              icon: Icons.person_rounded,
              label: 'Artists',
              onTap: onArtists,
            ),
            _DrawerItem(
              icon: Icons.folder_rounded,
              label: 'Folders',
              onTap: onFolders,
            ),
            _DrawerItem(
              icon: Icons.library_music_rounded,
              label: 'My Playlists',
              onTap: onPlaylists,
            ),
            _DrawerItem(
              icon: Icons.auto_awesome_rounded,
              label: 'Smart Playlists',
              onTap: onSmartPlaylists,
            ),
            _DrawerItem(
              icon: Icons.menu_book_rounded,
              label: 'Audiobooks',
              onTap: onAudiobooks,
            ),
            _DrawerItem(
              icon: Icons.queue_music_rounded,
              label: 'Queue',
              onTap: onQueue,
            ),
            _DrawerItem(
              icon: Icons.insights_rounded,
              label: 'Your Stats',
              onTap: onStats,
            ),
            const Spacer(),
            const Divider(height: 1),
            _DrawerItem(
              icon: Icons.settings_rounded,
              label: 'Settings',
              onTap: onSettings,
            ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }
}

class _DrawerItem extends StatelessWidget {
  const _DrawerItem({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      minTileHeight: 54,
      contentPadding: const EdgeInsets.symmetric(horizontal: 24),
      leading: Icon(icon, size: 21),
      title: Text(
        label.toUpperCase(),
        style: const TextStyle(fontSize: 12, letterSpacing: 1.2),
      ),
      onTap: onTap,
    );
  }
}

class AlbumsPage extends StatelessWidget {
  const AlbumsPage({super.key, required this.songs, required this.player});

  final List<Song> songs;
  final PlayerController player;

  @override
  Widget build(BuildContext context) {
    return _GroupedLibraryPage(
      title: 'Albums',
      groups: groupSongs(
        songs,
        (song) => '${song.album}\u0000${song.albumArtist}',
      ).map((album, tracks) => MapEntry(album, inTrackOrder(tracks))),
      player: player,
      albumOrder: true,
      name: (tracks) => tracks.first.album,
      detail: (tracks) => tracks.first.albumArtist,
    );
  }
}

class ArtistsPage extends StatelessWidget {
  const ArtistsPage({super.key, required this.songs, required this.player});

  final List<Song> songs;
  final PlayerController player;

  @override
  Widget build(BuildContext context) {
    return _GroupedLibraryPage(
      title: 'Artists',
      groups: groupSongs(songs, (song) => song.artist),
      player: player,
      albumOrder: true,
      artistStats: true,
      detail: (tracks) {
        final albums = tracks
            .map((song) => (song.album, song.albumArtist))
            .toSet()
            .length;
        return '$albums ${albums == 1 ? 'album' : 'albums'}';
      },
    );
  }
}

/// Songs by the folder their file is in. Each folder lists only its own
/// files.
// shortcut: a flat list of folder paths, not a tree; nest them if libraries
// with deep folder structures need it.
class FoldersPage extends StatelessWidget {
  const FoldersPage({super.key, required this.songs, required this.player});

  final List<Song> songs;
  final PlayerController player;

  @override
  Widget build(BuildContext context) {
    return _GroupedLibraryPage(
      title: 'Folders',
      groups: groupSongs(
        songs,
        (song) => song.folder.isEmpty ? 'Unknown folder' : song.folder,
      ),
      player: player,
      detail: (tracks) => _trackCount(tracks.length),
    );
  }
}

class _GroupedLibraryPage extends StatefulWidget {
  const _GroupedLibraryPage({
    required this.title,
    required this.groups,
    required this.player,
    required this.detail,
    this.name,
    this.albumOrder = false,
    this.artistStats = false,
  });

  /// Each group is an artist, whose page links to their listening stats.
  final bool artistStats;
  final String title;
  final Map<String, List<Song>> groups;
  final PlayerController player;
  final String Function(List<Song> tracks) detail;

  /// A group's name when it is not its key.
  final String Function(List<Song> tracks)? name;

  /// Passed on to the [SongCollectionPage] a group opens.
  final bool albumOrder;

  @override
  State<_GroupedLibraryPage> createState() => _GroupedLibraryPageState();
}

class _GroupedLibraryPageState extends State<_GroupedLibraryPage> {
  final _scrollController = ScrollController();
  final _filterController = TextEditingController();

  @override
  void dispose() {
    _scrollController.dispose();
    _filterController.dispose();
    super.dispose();
  }

  void _filterChanged() {
    setState(() {});
    if (_scrollController.hasClients) _scrollController.jumpTo(0);
  }

  Widget _filterField() => Padding(
    padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
    child: TextField(
      controller: _filterController,
      onChanged: (_) => _filterChanged(),
      textInputAction: TextInputAction.search,
      textAlignVertical: TextAlignVertical.center,
      // Otherwise the keyboard comes back after an opened page closes.
      onTapOutside: (_) => FocusManager.instance.primaryFocus?.unfocus(),
      decoration: InputDecoration(
        hintText: 'Filter ${widget.title.toLowerCase()}',
        prefixIcon: const Icon(Icons.search_rounded),
        filled: false,
        isDense: true,
        border: const OutlineInputBorder(borderRadius: BorderRadius.zero),
        suffixIcon: _filterController.text.isEmpty
            ? null
            : IconButton(
                tooltip: 'Clear filter',
                iconSize: 20,
                onPressed: () {
                  _filterController.clear();
                  _filterChanged();
                },
                icon: const Icon(Icons.close_rounded),
              ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final _GroupedLibraryPage(:title, :groups, :player, :detail, :name) =
        widget;
    final layout = lookOptions.value.listLayout;
    // Album keys hold the album artist too, so either name finds an album.
    final entries = [
      for (final entry in groups.entries)
        if (textMatches(entry.key, _filterController.text)) entry,
    ];
    String label(int index) =>
        name?.call(entries[index].value) ?? entries[index].key;
    void open(BuildContext context, int index) => Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SongCollectionPage(
          title: label(index),
          subtitle: _trackCount(entries[index].value.length),
          songs: entries[index].value,
          player: player,
          albumOrder: widget.albumOrder,
          actions: [
            if (widget.artistStats)
              IconButton(
                tooltip: 'Your stats for ${entries[index].key}',
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => ArtistStatsPage(
                      artist: entries[index].key,
                      player: player,
                      library: player.library,
                    ),
                  ),
                ),
                icon: const Icon(Icons.insights_rounded),
              ),
          ],
        ),
      ),
    );
    // Long-press: the whole group into the current queue, another or a new one.
    void addToQueues(BuildContext context, int index) {
      HapticFeedback.selectionClick();
      _showAddToQueues(
        context,
        entries[index].value,
        player,
        (message, {action}) => ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(message), action: action)),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(
          title.toUpperCase(),
          style: const TextStyle(fontSize: 14, letterSpacing: 2.4),
        ),
        actions: [
          IconButton(
            tooltip: 'Queue',
            onPressed: () => showQueueSheet(context, player),
            icon: const Icon(Icons.queue_music_rounded),
          ),
        ],
      ),
      body: groups.isEmpty
          ? Center(child: Text('No ${title.toLowerCase()} found.'))
          : Column(
              children: [
                _filterField(),
                Expanded(
                  child: entries.isEmpty
                      ? const Center(child: Text('No matches.'))
                      : FastScroller(
                          controller: _scrollController,
                          labelAt: (fraction) => indexLetterOf(
                            label((fraction * (entries.length - 1)).round()),
                          ),
                          child: layout != ListLayout.grid
                              ? ListView.builder(
                                  controller: _scrollController,
                                  // Fixed row height, so fast-scroll jumps skip the rows between.
                                  prototypeItem: _CollectionTile(
                                    song: entries.first.value.first,
                                    title: '',
                                    subtitle: '',
                                    onTap: () {},
                                  ),
                                  padding: const EdgeInsets.fromLTRB(
                                    12,
                                    8,
                                    12,
                                    32,
                                  ),
                                  itemCount: entries.length,
                                  itemBuilder: (context, index) =>
                                      _CollectionTile(
                                        song: entries[index].value.first,
                                        title: label(index),
                                        subtitle: detail(entries[index].value),
                                        onTap: () => open(context, index),
                                        onLongPress: () =>
                                            addToQueues(context, index),
                                      ),
                                )
                              : GridView.builder(
                                  controller: _scrollController,
                                  padding: const EdgeInsets.fromLTRB(
                                    20,
                                    12,
                                    20,
                                    32,
                                  ),
                                  itemCount: entries.length,
                                  gridDelegate:
                                      const SliverGridDelegateWithFixedCrossAxisCount(
                                        crossAxisCount: 2,
                                        mainAxisSpacing: 24,
                                        crossAxisSpacing: 18,
                                        childAspectRatio: 0.76,
                                      ),
                                  itemBuilder: (context, index) {
                                    final tracks = entries[index].value;
                                    return InkWell(
                                      onTap: () => open(context, index),
                                      onLongPress: () =>
                                          addToQueues(context, index),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Expanded(
                                            child: LayoutBuilder(
                                              builder: (context, constraints) =>
                                                  Center(
                                                    child: _DeviceArtwork(
                                                      song: tracks.first,
                                                      shape: lookOptions
                                                          .value
                                                          .artShape,
                                                      size: math.min(
                                                        constraints.maxWidth,
                                                        constraints.maxHeight,
                                                      ),
                                                    ),
                                                  ),
                                            ),
                                          ),
                                          const SizedBox(height: 12),
                                          Text(
                                            label(index),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontWeight: FontWeight.w500,
                                            ),
                                          ),
                                          const SizedBox(height: 4),
                                          Text(
                                            detail(tracks).toUpperCase(),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              color: Theme.of(context)
                                                  .colorScheme
                                                  .onSurfaceVariant,
                                              fontSize: 10,
                                              letterSpacing: 1,
                                            ),
                                          ),
                                        ],
                                      ),
                                    );
                                  },
                                ),
                        ),
                ),
              ],
            ),
    );
  }
}

class SongCollectionPage extends StatefulWidget {
  const SongCollectionPage({
    super.key,
    required this.title,
    required this.subtitle,
    required this.songs,
    required this.player,
    this.playlist,
    this.actions = const [],
    this.albumOrder = false,
    this.source = PlaySource.browse,
  });

  /// Kept with each play, for the stats.
  final PlaySource source;
  final String title;
  final String subtitle;
  final List<Song> songs;
  final PlayerController player;

  /// Set when showing a playlist, so songs can be removed from it.
  final String? playlist;
  final List<Widget> actions;

  /// Lists songs album by album in track order, with a menu to switch to
  /// title order. Otherwise [songs] keep the order they came in.
  final bool albumOrder;

  @override
  State<SongCollectionPage> createState() => _SongCollectionPageState();
}

class _SongCollectionPageState extends State<SongCollectionPage>
    with _SongSelection<SongCollectionPage> {
  @override
  String? get selectionPlaylist => widget.playlist;

  @override
  List<Song> get selectableSongs => _songs;

  @override
  PlayerController get selectionPlayer => widget.player;

  (List<Song>, List<Song>, List<Song>)? _cache;
  bool _byTitle = false;

  /// The page's songs as the library has them now: with edited tags, and
  /// without trashed files.
  List<Song> get _songs {
    final library = widget.player.library;
    if (_cache case (final songs, final from, final fresh)
        when identical(songs, widget.songs) && identical(from, library)) {
      return fresh;
    }
    final byId = {for (final song in library) song.id: song};
    var fresh = [for (final song in widget.songs) ?byId[song.id]];
    if (widget.albumOrder) {
      fresh = _byTitle
          ? (fresh..sort(
              (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
            ))
          : inAlbumOrder(fresh);
    }
    _cache = (widget.songs, library, fresh);
    return fresh;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.player,
      builder: (context, _) => selectionScope(_buildScaffold(_songs)),
    );
  }

  Widget _buildScaffold(List<Song> songs) {
    final playlist = widget.playlist;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.title.toUpperCase(),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 14, letterSpacing: 1.6),
        ),
        actions: [
          ...widget.actions,
          if (widget.albumOrder)
            PopupMenuButton<bool>(
              tooltip: 'Sort by',
              icon: const Icon(Icons.sort_rounded),
              initialValue: _byTitle,
              onSelected: (byTitle) => setState(() {
                _byTitle = byTitle;
                _cache = null;
              }),
              itemBuilder: (context) => [
                for (final (byTitle, label) in const [
                  (false, 'Album order'),
                  (true, 'Title'),
                ])
                  CheckedPopupMenuItem(
                    value: byTitle,
                    checked: byTitle == _byTitle,
                    child: Text(label),
                  ),
              ],
            ),
        ],
      ),
      bottomNavigationBar: selecting ? selectionBar() : null,
      body: songs.isEmpty
          ? const Center(child: Text('No songs left here.'))
          : playlist == null
          ? ListView.builder(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 32),
              itemCount: songs.length + 1,
              itemBuilder: (context, index) => index == 0
                  ? _header(context, songs)
                  : _tile(context, songs, index - 1),
            )
          // Drag handles, since long-press already selects.
          : ReorderableListView.builder(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 32),
              header: _header(context, songs),
              buildDefaultDragHandles: false,
              itemCount: songs.length,
              onReorderItem: (from, to) {
                final ordered = [...songs];
                ordered.insert(to, ordered.removeAt(from));
                PlaylistStore.instance.reorder(playlist, ordered);
              },
              itemBuilder: (context, index) => Row(
                key: ValueKey(songs[index].id),
                children: [
                  Expanded(child: _tile(context, songs, index)),
                  ReorderableDragStartListener(
                    index: index,
                    child: const Padding(
                      padding: EdgeInsets.all(12),
                      child: Icon(Icons.drag_handle_rounded),
                    ),
                  ),
                ],
              ),
            ),
    );
  }

  Widget _header(BuildContext context, List<Song> songs) => Padding(
    padding: const EdgeInsets.fromLTRB(8, 8, 8, 24),
    child: Row(
      children: [
        _DeviceArtwork(
          song: songs.first,
          size: 96,
          shape: lookOptions.value.artShape,
        ),
        const SizedBox(width: 18),
        Expanded(
          child: Text(
            widget.subtitle.toUpperCase(),
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
              fontSize: 11,
              letterSpacing: 1.2,
            ),
          ),
        ),
      ],
    ),
  );

  Widget _tile(BuildContext context, List<Song> songs, int index) {
    final song = songs[index];
    final player = widget.player;
    return SongTile(
      song: song,
      active: player.currentSong?.id == song.id,
      selected: selecting ? selectedIds.contains(song.id) : null,
      onTap: () async {
        if (selecting) return toggleSelected(song);
        // Next/previous follow this page's order, not the whole library.
        try {
          await player.playAt(
            index,
            order: songs,
            source: widget.playlist != null
                ? PlaySource.playlist
                : widget.source,
          );
        } catch (_) {
          return _notify('This audio file could not be played.');
        }
        if (context.mounted) {
          Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => NowPlayingPage(controller: player),
            ),
          );
        }
      },
      onQueue: () => player.addToQueue(song),
      onLongPress: () => toggleSelected(song),
      onActions: () => showSongActions(
        context,
        song: song,
        player: player,
        playlist: widget.playlist,
      ),
      onPlayNext: () => _playNextOne(song),
      onOtherQueue: () => _showAddToQueues(context, [song], player, _notify),
      onPlaylist: () => showAddToPlaylist(context, [song]),
      onTrash: () => _trash([song], player.library, _notify),
    );
  }
}

/// Five stars rating the song; tapping its current rating clears it.
class _RatingStars extends StatelessWidget {
  const _RatingStars({required this.song, required this.centered});

  final Song song;
  final bool centered;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Ratings.instance,
    builder: (context, _) {
      final stars = Ratings.instance.of(song);
      final color = Theme.of(context).colorScheme.primary;
      return Row(
        mainAxisAlignment: centered
            ? MainAxisAlignment.center
            : MainAxisAlignment.start,
        children: [
          for (var n = 1; n <= 5; n++)
            IconButton(
              tooltip: n == stars ? 'Clear rating' : 'Rate $n of 5',
              visualDensity: VisualDensity.compact,
              iconSize: 22,
              onPressed: () {
                HapticFeedback.selectionClick();
                Ratings.instance.rate(song, n == stars ? 0 : n);
              },
              icon: Icon(
                n <= stars ? Icons.star_rounded : Icons.star_outline_rounded,
                color: n <= stars ? color : _fg(context, 0.4),
              ),
            ),
        ],
      );
    },
  );
}

/// Heart that adds or removes the song from the Favourites playlist.
class _FavouriteButton extends StatelessWidget {
  const _FavouriteButton({required this.song});

  final Song song;

  @override
  Widget build(BuildContext context) {
    final store = PlaylistStore.instance;
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final liked = store.contains(PlaylistStore.favourites, song);
        return IconButton(
          tooltip: liked ? 'Remove from Favourites' : 'Add to Favourites',
          onPressed: () {
            HapticFeedback.lightImpact();
            liked
                ? store.remove(PlaylistStore.favourites, song)
                : store.add(PlaylistStore.favourites, song);
          },
          icon: Icon(
            liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
            color: liked ? Theme.of(context).colorScheme.primary : null,
          ),
        );
      },
    );
  }
}

String _trackCount(int count) => '$count ${count == 1 ? 'track' : 'tracks'}';

/// Long-press menu for a song: queue, playlists, and navigation.
/// Opens the library songs matching [match], e.g. one album or artist.
void openSongsWhere(
  BuildContext context,
  PlayerController player,
  String title,
  bool Function(Song other) match,
) {
  final songs = player.library.where(match).toList(growable: false);
  if (songs.isEmpty) return;
  Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => SongCollectionPage(
        title: title,
        subtitle: _trackCount(songs.length),
        songs: songs,
        player: player,
        albumOrder: true,
      ),
    ),
  );
}

Future<void> showSongActions(
  BuildContext context, {
  required Song song,
  required PlayerController player,
  String? playlist,
}) {
  HapticFeedback.mediumImpact();
  // Otherwise focus (and the keyboard) returns to the search box when sheets close.
  FocusManager.instance.primaryFocus?.unfocus();
  void notify(String message, {SnackBarAction? action}) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          action: action,
          // Long enough to reach Undo.
          duration: Duration(seconds: action == null ? 4 : 8),
        ),
      );
  }

  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheetContext) {
      void run(Future<void> Function() action, String message) {
        Navigator.pop(sheetContext);
        action().then(
          (_) => notify(message),
          onError: (Object _) => notify('Could not update the queue.'),
        );
      }

      void open(String title, bool Function(Song other) match) {
        Navigator.pop(sheetContext);
        openSongsWhere(context, player, title, match);
      }

      final idle = player.currentSong == null;
      return SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: NovaArtwork(song: song, size: 48),
                title: Text(
                  song.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  '${song.artist} / ${song.album}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const Divider(),
              ListTile(
                leading: const Icon(Icons.playlist_play_rounded),
                title: const Text('Play next'),
                onTap: () => run(
                  () => player.playNext(song),
                  idle ? 'Playing ${song.title}' : 'Playing ${song.title} next',
                ),
              ),
              ListTile(
                leading: const Icon(Icons.library_add_rounded),
                title: const Text('Play in a new queue'),
                subtitle: const Text('The queue playing now keeps its place'),
                onTap: () {
                  Navigator.pop(sheetContext);
                  QueueSet.instance
                      .playInNew(song, player)
                      .then(
                        (made) => notify(
                          made
                              ? 'Playing ${song.title} in '
                                    '${QueueSet.instance.current.name}'
                              : 'You have $maxQueues queues. Delete one first.',
                        ),
                        onError: (Object _) =>
                            notify('Could not start a new queue.'),
                      );
                },
              ),
              ListTile(
                leading: const Icon(Icons.queue_music_rounded),
                title: const Text('Add to queue'),
                onTap: () => run(
                  () => player.addToQueue(song),
                  idle
                      ? 'Playing ${song.title}'
                      : 'Added ${song.title} to queue',
                ),
              ),
              ListTile(
                leading: const Icon(Icons.add_to_queue_rounded),
                title: const Text('Add to another queue'),
                onTap: () {
                  Navigator.pop(sheetContext);
                  _showAddToQueues(context, [song], player, notify);
                },
              ),
              ListTile(
                leading: const Icon(Icons.playlist_add_rounded),
                title: const Text('Add to playlist'),
                onTap: () {
                  Navigator.pop(sheetContext);
                  showAddToPlaylist(context, [song]);
                },
              ),
              if (playlist != null)
                ListTile(
                  leading: const Icon(Icons.playlist_remove_rounded),
                  title: Text('Remove from $playlist'),
                  onTap: () => run(
                    () => PlaylistStore.instance.remove(playlist, song),
                    'Removed ${song.title} from $playlist',
                  ),
                ),
              ListTile(
                leading: const Icon(Icons.edit_outlined),
                title: const Text('Edit tags'),
                onTap: () {
                  Navigator.pop(sheetContext);
                  _editTags(
                    context,
                    [song],
                  ).then((message) => message == null ? null : notify(message));
                },
              ),
              if (Theme.of(context).platform == TargetPlatform.android)
                ListTile(
                  leading: const Icon(Icons.graphic_eq_rounded),
                  title: const Text('Audio spectrum'),
                  subtitle: const Text(
                    'See its real quality, or compare files',
                  ),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            SpectrumPage(song: song, library: player.library),
                      ),
                    );
                  },
                ),
              ListTile(
                leading: const Icon(Icons.image_search_rounded),
                title: const Text('Download cover art'),
                onTap: () {
                  Navigator.pop(sheetContext);
                  _chooseCover(context, song, player.library, notify);
                },
              ),
              if (Theme.of(context).platform == TargetPlatform.android)
                ListTile(
                  leading: const Icon(Icons.add_photo_alternate_outlined),
                  title: const Text('Use an image from your phone'),
                  subtitle: const Text('As the cover of the whole album'),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    _coverFromPhone(song, player.library).then(notify);
                  },
                ),
              if (Theme.of(context).platform == TargetPlatform.android)
                ListTile(
                  leading: const Icon(Icons.save_as_outlined),
                  title: const Text('Write lyrics and cover into file'),
                  subtitle: const Text('So other players and devices see them'),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    _writeIntoFile(song).then(notify);
                  },
                ),
              if (MusicLibrary.hasCover(song))
                ListTile(
                  leading: const Icon(Icons.hide_image_outlined),
                  title: const Text('Remove downloaded cover'),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    _removeCover(song, player.library).then(notify);
                  },
                ),
              ListTile(
                leading: const Icon(Icons.album_outlined),
                title: const Text('Go to album'),
                subtitle: Text(song.album),
                onTap: () => open(song.album, song.sameAlbum),
              ),
              ListTile(
                leading: const Icon(Icons.person_outline_rounded),
                title: const Text('Go to artist'),
                subtitle: Text(song.artist),
                onTap: () =>
                    open(song.artist, (other) => other.artist == song.artist),
              ),
              ListTile(
                leading: const Icon(Icons.delete_outline_rounded),
                title: const Text('Move to trash'),
                onTap: () {
                  Navigator.pop(sheetContext);
                  _trash([song], player.library, notify);
                },
              ),
            ],
          ),
        ),
      );
    },
  );
}

typedef _Notify = void Function(String message, {SnackBarAction? action});

/// Moves [songs] to the phone's trash, with Undo; false when they were not.
Future<bool> _trash(
  List<Song> songs,
  List<Song> library,
  _Notify notify,
) async {
  // Deleting one CUE track would delete its whole album's file.
  final ids = {for (final song in songs) song.id};
  final files = {
    for (final song in songs)
      if (song.cueTrack > 0) song.uri,
  };
  if (library.any(
    (song) => files.contains(song.uri) && !ids.contains(song.id),
  )) {
    notify(
      'These tracks share one file with the rest of their album. Select the '
      'whole album to delete it.',
    );
    return false;
  }
  final musicLibrary = MusicLibrary();
  try {
    if (!await musicLibrary.trashSongs(songs)) return false;
  } on PlatformException catch (error) {
    notify(error.message ?? 'Could not delete the songs.');
    return false;
  } catch (_) {
    notify('Could not delete the songs.');
    return false;
  }
  notify(
    'Moved ${_trackCount(songs.length)} to the trash',
    action: SnackBarAction(
      label: 'Undo',
      onPressed: () => musicLibrary
          .trashSongs(songs, restore: true)
          .catchError((Object _) => false),
    ),
  );
  return true;
}

/// Lets the user add [songs] to any of their queues, or to a new one.
Future<void> _showAddToQueues(
  BuildContext context,
  List<Song> songs,
  PlayerController player,
  _Notify notify,
) {
  if (songs.isEmpty) return Future.value();
  final set = QueueSet.instance;
  final what = songs.length == 1
      ? songs.first.title
      : _trackCount(songs.length);
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheetContext) => SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(
                'Add $what to',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            for (final (i, queue) in set.queues.indexed)
              ListTile(
                leading: Icon(
                  i == set.active
                      ? Icons.play_circle_outline_rounded
                      : Icons.queue_music_rounded,
                ),
                title: Text(queue.name),
                subtitle: Text(
                  i == set.active
                      ? 'Playing now'
                      : _trackCount(queue.ids.length),
                ),
                onTap: () async {
                  Navigator.pop(sheetContext);
                  try {
                    if (i == set.active) {
                      for (final song in songs) {
                        await player.addToQueue(song);
                      }
                    } else {
                      await set.addTo(i, songs);
                    }
                    notify('Added $what to ${queue.name}');
                  } catch (_) {
                    notify('Could not update the queue.');
                  }
                },
              ),
            ListTile(
              leading: const Icon(Icons.add_rounded),
              title: const Text('New queue'),
              subtitle: const Text('Waits until you switch to it'),
              onTap: () async {
                Navigator.pop(sheetContext);
                notify(
                  await set.addNew(songs)
                      ? 'Added $what to ${set.queues.last.name}'
                      : 'You have $maxQueues queues. Delete one first.',
                );
              },
            ),
          ],
        ),
      ),
    ),
  );
}

Future<String> _writeIntoFile(Song song) async {
  try {
    final done = await MusicLibrary().writeIntoFiles([song]);
    return switch (done) {
      null => 'Nothing changed',
      (written: 0, unchanged: _, error: final String error) =>
        'Could not write: $error',
      (written: 0, unchanged: > 0, error: null) => 'Already in the file',
      (written: 0, unchanged: _, error: null) =>
        'No downloaded lyrics or cover to write',
      _ => 'Saved into ${song.fileName}',
    };
  } on PlatformException catch (error) {
    return error.message ?? 'Could not write into the file';
  }
}

/// Lets the user fix tags of [songs] in the app: the title of one song,
/// and the artist, album and album artist of one or many. Returns the
/// message to show, or null when nothing changed.
Future<String?> _editTags(BuildContext context, List<Song> songs) async {
  // Otherwise the search box takes focus (and the keyboard) back on close.
  FocusManager.instance.primaryFocus?.unfocus();
  final labels = {
    if (songs.length == 1) 'title': 'Title',
    'artist': 'Artist',
    'album': 'Album',
    'albumArtist': 'Album artist',
    'genre': 'Genre',
  };
  String tag(Song song, String key) => switch (key) {
    'title' => song.title,
    'artist' => song.artist,
    'album' => song.album,
    'genre' => song.genre == 'Unknown genre' ? '' : song.genre,
    _ => song.albumArtist,
  };
  // The value every song has, or null when they differ.
  final shared = {
    for (final key in labels.keys)
      key: songs.every((song) => tag(song, key) == tag(songs.first, key))
          ? tag(songs.first, key)
          : null,
  };
  final fields = {
    for (final key in labels.keys)
      key: TextEditingController(text: shared[key] ?? ''),
  };
  final edited = songs.any(MusicLibrary.hasEditedTags);
  // A map saves, false resets to the files' tags, null cancels.
  final Object? answer = await showDialog<Object>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(
        songs.length == 1
            ? 'Edit tags'
            : 'Edit tags of ${_trackCount(songs.length)}',
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final MapEntry(:key, :value) in fields.entries)
              TextField(
                controller: value,
                textCapitalization: TextCapitalization.words,
                decoration: InputDecoration(
                  labelText: labels[key],
                  hintText: shared[key] == null
                      ? 'Different on each; empty keeps them'
                      : null,
                ),
              ),
            const SizedBox(height: 12),
            Text(
              'Saved in Nova only; the files and other apps keep their tags.',
              style: Theme.of(dialogContext).textTheme.bodySmall,
            ),
          ],
        ),
      ),
      actions: [
        if (edited)
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Reset'),
          ),
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialogContext, {
            for (final MapEntry(:key, :value) in fields.entries)
              key: value.text.trim(),
          }),
          child: const Text('Save'),
        ),
      ],
    ),
  );
  if (answer == null) return null;
  if (answer == false) {
    await MusicLibrary().editTags(songs, null);
    return 'Tags reset to the files\' own.';
  }
  final changes = {
    for (final MapEntry(:key, :value)
        in (answer as Map<String, String>).entries)
      if (value.isNotEmpty && value != shared[key]) key: value,
  };
  if (changes.isEmpty) return null;
  await MusicLibrary().editTags(songs, changes);
  return 'Tags saved.';
}

/// Songs of [song]'s album in [library], which share its cover.
List<Song> _albumOf(Song song, List<Song> library) {
  if (song.album == 'Unknown album') return [song];
  final album = [
    for (final other in library)
      if (song.sameAlbum(other)) other,
  ];
  return album.isEmpty ? [song] : album;
}

/// Lets the user pick [song]'s cover among the albums the cover sites find and
/// saves it for the whole album.
Future<void> _chooseCover(
  BuildContext context,
  Song song,
  List<Song> library,
  void Function(String message) notify,
) async {
  notify('Looking for the cover of ${song.album}...');
  final List<CoverChoice> choices;
  try {
    choices = await findCovers(song);
  } catch (_) {
    return notify('Could not reach the cover sites. Check your connection.');
  }
  if (choices.isEmpty) return notify('No cover found for ${song.album}.');
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).hideCurrentSnackBar();
  final choice = await showModalBottomSheet<CoverChoice>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheetContext) => SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(sheetContext).height * 0.7,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
              child: Text(
                'Pick the cover',
                style: Theme.of(sheetContext).textTheme.titleLarge,
              ),
            ),
            Expanded(
              child: GridView.count(
                crossAxisCount: 2,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                mainAxisSpacing: 12,
                crossAxisSpacing: 12,
                childAspectRatio: 0.8,
                children: [
                  for (final choice in choices)
                    InkWell(
                      onTap: () => Navigator.pop(sheetContext, choice),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          AspectRatio(
                            aspectRatio: 1,
                            child: Image.network(
                              choice.preview.toString(),
                              fit: BoxFit.cover,
                              errorBuilder: (_, _, _) =>
                                  const Center(child: Text('No cover')),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            '${choice.title} · ${choice.source}',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
  if (choice == null) return;
  try {
    final cover = await downloadCover(choice);
    for (final track in _albumOf(song, library)) {
      await MusicLibrary().saveCover(track, cover);
    }
    notify('Saved the cover of ${song.album}.');
  } on HttpException {
    notify('${choice.title} has no cover. Pick another.');
  } catch (_) {
    notify('Could not download the cover. Check your connection.');
  }
}

/// Lets the user pick an image on the phone and saves it as the cover of
/// [song]'s album, like a downloaded one.
Future<String> _coverFromPhone(Song song, List<Song> library) async {
  try {
    final image = await MusicLibrary().pickImage();
    if (image == null) return 'No image picked.';
    for (final track in _albumOf(song, library)) {
      await MusicLibrary().saveCover(track, image);
    }
    return 'Cover set for ${song.album}.';
  } on PlatformException catch (error) {
    return error.message ?? 'Could not use that image.';
  }
}

/// Removes the saved cover from every song of [song]'s album.
Future<String> _removeCover(Song song, List<Song> library) async {
  for (final track in _albumOf(song, library)) {
    if (MusicLibrary.hasCover(track)) await MusicLibrary().removeCover(track);
  }
  return 'Removed the downloaded cover of ${song.album}.';
}

/// Ticks/unticks playlists for [songs]; stays open so several can be
/// changed. A playlist is ticked when it has all of them.
Future<void> showAddToPlaylist(BuildContext context, List<Song> songs) {
  FocusManager.instance.primaryFocus?.unfocus();
  final store = PlaylistStore.instance;
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheetContext) => SafeArea(
      child: ListenableBuilder(
        listenable: store,
        builder: (context, _) => SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: Text(
                  songs.length == 1
                      ? 'Add "${songs.first.title}" to'
                      : 'Add ${songs.length} songs to',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: TextButton(
                  onPressed: () => Navigator.pop(sheetContext),
                  child: const Text('Done'),
                ),
              ),
              ListTile(
                leading: const Icon(Icons.add_rounded),
                title: const Text('New playlist'),
                onTap: () async {
                  final name = await _askPlaylistName(
                    sheetContext,
                    initial: suggestPlaylistName(songs, taken: store.names),
                  );
                  if (name != null && name.isNotEmpty) {
                    await store.addAll(name, songs);
                  }
                },
              ),
              for (final name in store.names)
                CheckboxListTile(
                  value: songs.every((song) => store.contains(name, song)),
                  title: Text(name),
                  subtitle: Text(_trackCount(store.lengthOf(name))),
                  onChanged: (checked) => checked == true
                      ? store.addAll(name, songs)
                      : store.removeAll(name, songs),
                ),
            ],
          ),
        ),
      ),
    ),
  );
}

Future<String?> _askPlaylistName(
  BuildContext context, {
  String initial = '',
  String action = 'Create',
}) {
  // Selected, so typing replaces a suggested name in one go.
  final controller = TextEditingController(text: initial)
    ..selection = TextSelection(baseOffset: 0, extentOffset: initial.length);
  return showDialog<String>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('New playlist'),
      content: TextField(
        controller: controller,
        autofocus: true,
        textCapitalization: TextCapitalization.sentences,
        decoration: const InputDecoration(hintText: 'Playlist name'),
        onSubmitted: (value) => Navigator.pop(dialogContext, value.trim()),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialogContext, controller.text.trim()),
          child: Text(action),
        ),
      ],
    ),
  );
}

/// m:ss, or h:mm:ss from an hour up.
String _clockLabel(Duration time) {
  final seconds = math.max(time.inSeconds, 0);
  String two(int value) => value.toString().padLeft(2, '0');
  final minutes = seconds ~/ 60;
  return minutes >= 60
      ? '${minutes ~/ 60}:${two(minutes % 60)}:${two(seconds % 60)}'
      : '$minutes:${two(seconds % 60)}';
}

Future<void> _showPlaybackSheet(
  BuildContext context,
  PlayerController controller,
) {
  Future<void> change({double? speed, double? pitch, bool? skipSilence}) async {
    await controller.setPlayback(
      speed: speed,
      pitch: pitch,
      skipSilence: skipSilence,
    );
    await SettingsStore().savePlayback(
      speed: controller.speed,
      pitch: controller.pitch,
      skipSilence: controller.skipSilence,
    );
  }

  Widget slider(
    String label,
    double value,
    void Function(double value) onChanged,
  ) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 24),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('$label  ${value.toStringAsFixed(2)}×'),
        Row(
          children: [
            Expanded(
              child: Slider(
                value: value,
                min: 0.5,
                max: 2.0,
                // 0.05 steps, so 1.0 is easy to land on again.
                divisions: 30,
                onChanged: onChanged,
              ),
            ),
            TextButton(
              onPressed: value == 1 ? null : () => onChanged(1),
              child: const Text('Reset'),
            ),
          ],
        ),
      ],
    ),
  );

  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (sheet) => ListenableBuilder(
      listenable: controller,
      builder: (sheet, _) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            slider('Speed', controller.speed, (v) => change(speed: v)),
            slider('Pitch', controller.pitch, (v) => change(pitch: v)),
            SwitchListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 24),
              title: const Text('Skip silence'),
              subtitle: const Text('Jump over quiet gaps in the audio.'),
              value: controller.skipSilence,
              onChanged: (on) => change(skipSilence: on),
            ),
          ],
        ),
      ),
    ),
  );
}

Future<void> _showSleepSheet(
  BuildContext context,
  PlayerController controller,
) {
  void choose(BuildContext sheet, Duration? after) {
    controller.setSleepTimer(after);
    Navigator.pop(sheet);
  }

  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (sheet) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const ListTile(title: Text('Pause playback after')),
          for (final minutes in const [15, 30, 45, 60])
            ListTile(
              leading: const Icon(Icons.timer_outlined),
              title: Text('$minutes minutes'),
              onTap: () => choose(sheet, Duration(minutes: minutes)),
            ),
          ListTile(
            leading: const Icon(Icons.music_off_outlined),
            title: const Text('End of this song'),
            onTap: () => choose(sheet, null),
          ),
          if (controller.sleepTimerOn)
            ListTile(
              leading: const Icon(Icons.close_rounded),
              title: const Text('Turn off timer'),
              onTap: () {
                controller.cancelSleepTimer();
                Navigator.pop(sheet);
              },
            ),
        ],
      ),
    ),
  );
}

/// Songs played before, newest first, from the listening history.
class _RecentlyPlayed extends StatefulWidget {
  const _RecentlyPlayed({required this.controller});

  final PlayerController controller;

  @override
  State<_RecentlyPlayed> createState() => _RecentlyPlayedState();
}

class _RecentlyPlayedState extends State<_RecentlyPlayed>
    with _SongSelection<_RecentlyPlayed> {
  List<Song> _songs = const [];

  @override
  List<Song> get selectableSongs => _songs;

  @override
  PlayerController get selectionPlayer => widget.controller;

  // The song playing now is only logged when it ends; count it already,
  // like Smart Playlists and Your Stats do.
  late final _history = ListeningHistory.instance.load().then(
    (history) => [...history, ?widget.controller.currentListen],
  );

  Future<void> _play(Song song) async {
    final controller = widget.controller;
    final wasPlaying = controller.currentSong != null;
    // Plays it now and keeps the queue: it goes first in line, then we skip.
    await controller.playNext(song);
    if (wasPlaying) await controller.next();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<PlayRecord>>(
      future: _history,
      builder: (context, snapshot) {
        final history = snapshot.data;
        if (history == null) {
          return const Center(child: CircularProgressIndicator());
        }
        final songs = _songs = recentlyPlayed(
          history,
          widget.controller.library,
        );
        if (songs.isEmpty) {
          return const Center(
            child: Padding(
              padding: EdgeInsets.all(32),
              child: Text(
                'Songs you play will show up here.',
                textAlign: TextAlign.center,
              ),
            ),
          );
        }
        final list = ListView.builder(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          itemCount: songs.length + 1,
          itemBuilder: (context, index) {
            if (index == 0) {
              if (selecting) {
                return const ListTile(
                  title: Text('Tap songs to add or remove them'),
                );
              }
              return ListTile(
                leading: const Icon(Icons.playlist_add_rounded),
                title: const Text('Make a playlist from these'),
                onTap: () {
                  // Closes the sheet: it would hide the saved message.
                  final navigator = Navigator.of(context)..pop();
                  openHistoryPlaylist(navigator, widget.controller);
                },
              );
            }
            final song = songs[index - 1];
            return ListTile(
              leading: NovaArtwork(song: song, size: 46),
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
              trailing: selecting
                  ? Icon(
                      selectedIds.contains(song.id)
                          ? Icons.check_circle_rounded
                          : Icons.radio_button_unchecked_rounded,
                      color: Theme.of(context).colorScheme.primary,
                    )
                  : null,
              onTap: () => selecting ? toggleSelected(song) : _play(song),
              onLongPress: () => toggleSelected(song),
            );
          },
        );
        return selectionScope(
          Column(
            children: [
              Expanded(child: list),
              if (selecting) selectionBar(),
            ],
          ),
        );
      },
    );
  }
}

/// Long-press selection of several songs, with a bar of actions for them.
mixin _SongSelection<T extends StatefulWidget> on State<T> {
  /// Ids of the ticked songs; selecting while not empty.
  final Set<String> selectedIds = {};

  /// The songs on screen in order; Select all and the actions follow it.
  List<Song> get selectableSongs;

  PlayerController get selectionPlayer;

  /// Set on a playlist's page, to remove songs from it.
  String? get selectionPlaylist => null;

  bool get selecting => selectedIds.isNotEmpty;

  void toggleSelected(Song song) {
    if (!selecting) HapticFeedback.selectionClick();
    setState(() {
      if (!selectedIds.remove(song.id)) selectedIds.add(song.id);
    });
  }

  List<Song> get _selection => [
    for (final song in selectableSongs)
      if (selectedIds.contains(song.id)) song,
  ];

  /// The ticked songs in list order; clears the selection.
  List<Song> _takeSelection() {
    final songs = _selection;
    setState(selectedIds.clear);
    return songs;
  }

  void _notify(String message, {SnackBarAction? action}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          action: action,
          duration: const Duration(seconds: 8),
        ),
      );
  }

  /// Back leaves selection before it leaves the page.
  Widget selectionScope(Widget child) => PopScope(
    canPop: !selecting,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) setState(selectedIds.clear);
    },
    child: child,
  );

  Future<void> _queueSelection() async {
    final songs = _takeSelection();
    try {
      for (final song in songs) {
        await selectionPlayer.addToQueue(song);
      }
      _notify('Added ${_trackCount(songs.length)} to queue');
    } catch (_) {
      _notify('Could not update the queue.');
    }
  }

  Future<void> _newQueueSelection() async {
    final songs = _takeSelection();
    final set = QueueSet.instance;
    if (!await set.addNew(songs)) {
      return _notify('You have $maxQueues queues. Delete one first.');
    }
    final index = set.queues.length - 1;
    _notify(
      'Made ${set.queues[index].name} with ${_trackCount(songs.length)}',
      action: SnackBarAction(
        label: 'Play',
        onPressed: () => set.switchTo(index, selectionPlayer),
      ),
    );
  }

  Future<void> _removeSelection(String playlist) async {
    final songs = _takeSelection();
    await PlaylistStore.instance.removeAll(playlist, songs);
    _notify('Removed ${_trackCount(songs.length)} from $playlist');
  }

  Future<void> _trashSelection() async {
    if (await _trash(_selection, selectionPlayer.library, _notify) && mounted) {
      setState(selectedIds.clear);
    }
  }

  Future<void> _playNextOne(Song song) async {
    final idle = selectionPlayer.currentSong == null;
    try {
      await selectionPlayer.playNext(song);
      _notify(idle ? 'Playing ${song.title}' : 'Playing ${song.title} next');
    } catch (_) {
      _notify('Could not update the queue.');
    }
  }

  Widget selectionBar() {
    final playlist = selectionPlaylist;
    return Material(
      color: Theme.of(context).colorScheme.surfaceContainerHigh,
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            IconButton(
              tooltip: 'Cancel selection',
              onPressed: () => setState(selectedIds.clear),
              icon: const Icon(Icons.close_rounded),
            ),
            Expanded(child: Text('${selectedIds.length} selected')),
            IconButton(
              tooltip: 'Select all',
              onPressed: () => setState(
                () => selectedIds.addAll(selectableSongs.map((s) => s.id)),
              ),
              icon: const Icon(Icons.select_all_rounded),
            ),
            IconButton(
              tooltip: 'Add to queue',
              onPressed: _queueSelection,
              icon: const Icon(Icons.queue_music_rounded),
            ),
            IconButton(
              tooltip: 'Add to another queue',
              onPressed: () => _showAddToQueues(
                context,
                _takeSelection(),
                selectionPlayer,
                _notify,
              ),
              icon: const Icon(Icons.add_to_queue_rounded),
            ),
            IconButton(
              tooltip: 'New queue',
              onPressed: _newQueueSelection,
              icon: const Icon(Icons.library_add_rounded),
            ),
            IconButton(
              tooltip: 'Add to playlist',
              onPressed: () => showAddToPlaylist(context, _takeSelection()),
              icon: const Icon(Icons.playlist_add_rounded),
            ),
            if (playlist != null)
              IconButton(
                tooltip: 'Remove from $playlist',
                onPressed: () => _removeSelection(playlist),
                icon: const Icon(Icons.playlist_remove_rounded),
              ),
            // Rarer actions go in a menu so the bar fits a phone's width.
            PopupMenuButton<VoidCallback>(
              tooltip: 'More',
              onSelected: (action) => action(),
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: () => _editTags(context, _takeSelection()).then(
                    (message) => message == null ? null : _notify(message),
                  ),
                  child: const ListTile(
                    leading: Icon(Icons.edit_outlined),
                    title: Text('Edit tags'),
                  ),
                ),
                PopupMenuItem(
                  value: _trashSelection,
                  child: const ListTile(
                    leading: Icon(Icons.delete_outline_rounded),
                    title: Text('Move to trash'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
