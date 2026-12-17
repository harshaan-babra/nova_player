part of 'music_home_page.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({
    super.key,
    required this.initialMode,
    required this.themeController,
    required this.onModeChanged,
    required this.initialLevelling,
    required this.onLevellingChanged,
    required this.initialSmartShuffle,
    required this.onSmartShuffleChanged,
    required this.initialEndless,
    required this.onEndlessChanged,
    required this.player,
    required this.onBitPerfectChanged,
    required this.onReload,
    required this.onFindDuplicates,
    required this.equalizer,
    required this.songCount,
  });

  final QueueMode initialMode;
  final ThemeController themeController;
  final Future<void> Function(QueueMode mode) onModeChanged;
  final LevellingMode initialLevelling;
  final Future<void> Function(LevellingMode mode) onLevellingChanged;
  final SmartShuffle initialSmartShuffle;
  final Future<void> Function(SmartShuffle shuffle) onSmartShuffleChanged;
  final bool initialEndless;
  final Future<void> Function(bool on) onEndlessChanged;
  final PlayerController player;
  final Future<void> Function(bool on) onBitPerfectChanged;

  /// Reloads the library on the home screen.
  final Future<void> Function() onReload;
  final VoidCallback onFindDuplicates;
  final AndroidEqualizer? equalizer;
  final int Function() songCount;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  /// Bumped on every setState, so the Advanced page, a route of its own,
  /// shows changes made there.
  final _changed = ValueNotifier(0);

  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    _changed.value++;
  }

  late QueueMode _mode;
  late LevellingMode _levelling;
  late SmartShuffle _smartShuffle;
  late bool _endless = widget.initialEndless;
  late bool _bitPerfect = widget.player.bitPerfect;
  late final Future<bool> _bitPerfectSupported =
      MusicLibrary.bitPerfectSupported().catchError((Object _) => false);

  Future<void> _toggleBitPerfect(bool on) async {
    if (on) {
      final sure = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          icon: const Icon(Icons.volume_up_rounded),
          title: const Text('Turn down your DAC first'),
          content: const Text(
            'Bit-perfect output sends music to your USB DAC untouched, so '
            "the phone's volume no longer makes it quieter. If your DAC or "
            'headphones have no volume control of their own, it plays at full '
            'volume. Take your headphones off or turn the DAC down before '
            'you press play.\n\n'
            'Other apps are silent while Nova plays this way, and the '
            'equalizer and volume levelling may not apply.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('Turn on'),
            ),
          ],
        ),
      );
      if (sure != true) return;
    }
    setState(() => _bitPerfect = on);
    await widget.onBitPerfectChanged(on);
  }

  String _bitPerfectDetail(Map<String, Object?> status) {
    if (!_bitPerfect) {
      return 'Off. Sends each song to a USB DAC exactly as it is';
    }
    if (status['active'] == true) {
      final khz = ((status['sampleRate'] as int? ?? 0) / 1000).toStringAsFixed(
        1,
      );
      return 'Bit-perfect to ${status['device']}: $khz kHz / '
          '${status['encoding']}';
    }
    return (status['reason'] as String?) ??
        'On. Plays bit-perfect when a USB DAC is connected';
  }

  String? _lyricsFolder;
  String? _backupFolder;
  DateTime? _lastBackup;
  List<({String uri, String name})> _musicFolders = const [];
  bool _scanning = false;

  @override
  void initState() {
    super.initState();
    _mode = widget.initialMode;
    _levelling = widget.initialLevelling;
    _smartShuffle = widget.initialSmartShuffle;
    widget.themeController.addListener(_themeChanged);
    MusicLibrary().lyricsFolder().then((folder) {
      if (mounted) setState(() => _lyricsFolder = folder);
    });
    _refreshBackup();
    _refreshFolders();
    QualityScan.instance.load();
  }

  Future<void> _refreshBackup() async {
    final folder = await MusicLibrary().backupFolder();
    final last = await lastAutoBackup();
    if (mounted) {
      setState(() {
        _backupFolder = folder;
        _lastBackup = last;
      });
    }
  }

  Future<void> _pickBackupFolder() async {
    try {
      final folder = await MusicLibrary().pickBackupFolder();
      if (folder == null) return;
      // A first backup straight away, so the folder is known to work.
      final saved = await runAutoBackup(force: true);
      _notify(
        saved
            ? 'Backed up to $folder. Nova saves a new backup every week.'
            : 'Could not save to $folder. Pick another folder.',
      );
    } catch (_) {
      _notify('That folder could not be used.');
    }
    await _refreshBackup();
  }

  Future<void> _stopAutoBackup() async {
    await MusicLibrary().clearBackupFolder();
    await _refreshBackup();
  }

  Future<void> _refreshFolders() async {
    final folders = await MusicLibrary().musicFolders();
    if (mounted) setState(() => _musicFolders = folders);
  }

  /// Re-indexes storage (when [reindex]) and reloads the library, reporting the result.
  Future<void> _rescan({bool reindex = true}) async {
    if (_scanning) return;
    setState(() => _scanning = true);
    final before = widget.songCount();
    try {
      if (reindex) await MusicLibrary().rescanStorage();
      await widget.onReload();
      final after = widget.songCount();
      final change = after - before;
      _notify(
        'Library has ${_trackCount(after)}'
        '${change == 0 ? '' : ' (${change > 0 ? '+' : ''}$change)'}.',
      );
    } catch (_) {
      _notify('Rescan failed. Try again.');
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  Future<void> _backUp() async {
    try {
      final day = DateTime.now().toIso8601String().substring(0, 10);
      final saved = await MusicLibrary().saveTextFile(
        'nova-backup-$day.json',
        'application/json',
        await createBackup(),
      );
      if (saved) _notify('Backup saved');
    } catch (_) {
      _notify('The backup could not be saved.');
    }
  }

  Future<void> _restore() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Restore a backup?'),
        content: const Text(
          'Your playlists, settings and listening history are replaced by '
          'the backup, then Nova restarts.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Pick backup'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      final text = await MusicLibrary().openTextFile();
      if (text == null) return;
      await restoreBackup(text);
      await MusicLibrary().restartApp();
    } on FormatException {
      _notify('That file is not a Nova backup. Nothing was changed.');
    } catch (_) {
      _notify('The backup could not be restored. Try again.');
    }
  }

  void _notify(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _pickLyricsFolder() async {
    final folder = await MusicLibrary().pickLyricsFolder();
    if (mounted) setState(() => _lyricsFolder = folder);
  }

  Future<void> _clearLyricsFolder() async {
    await MusicLibrary().clearLyricsFolder();
    if (mounted) setState(() => _lyricsFolder = null);
  }

  void _themeChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.themeController.removeListener(_themeChanged);
    _changed.dispose();
    super.dispose();
  }

  Future<void> _select(QueueMode mode) async {
    setState(() => _mode = mode);
    await widget.onModeChanged(mode);
  }

  /// A custom [base] is edited; any other theme is the start of a new one.
  void _editTheme(AppThemePreset base) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) =>
          ThemeEditorPage(controller: widget.themeController, base: base),
    ),
  );

  void _open(String title, Widget Function(BuildContext context) body) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => Scaffold(
          appBar: AppBar(title: Text(title)),
          body: ListenableBuilder(
            listenable: widget.themeController,
            builder: (context, _) => body(context),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final themes = widget.themeController;
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        children: [
          ListTile(
            leading: const Icon(Icons.palette_outlined),
            title: const Text('Appearance'),
            subtitle: Text('${themes.preset.name} / ${themes.mode.name}'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => _open('Appearance', _appearance),
          ),
          ListTile(
            leading: const Icon(Icons.text_fields_rounded),
            title: const Text('Font'),
            subtitle: Text(themes.font.name),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => _open('Font', _fonts),
          ),
          ListTile(
            leading: const Icon(Icons.format_size_rounded),
            title: const Text('Text size'),
            subtitle: Text(
              textScales.entries
                      .where((entry) => entry.value == themes.textScale)
                      .firstOrNull
                      ?.key ??
                  'Custom',
            ),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => _open('Text size', _sizes),
          ),
          ListTile(
            leading: const Icon(Icons.auto_awesome_rounded),
            title: const Text('Look & feel'),
            subtitle: Text(
              looks
                      .where((look) => look.options == lookOptions.value)
                      .firstOrNull
                      ?.name ??
                  'Custom',
            ),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => _open('Look & feel', _lookAndFeel),
          ),
          if (Theme.of(context).platform == TargetPlatform.android)
            ListTile(
              leading: const Icon(Icons.apps_rounded),
              title: const Text('App icon'),
              subtitle: const Text('Pick the icon on your home screen'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => _open('App icon', (_) => const AppIconPicker()),
            ),
          ListTile(
            leading: const Icon(Icons.folder_open_rounded),
            title: const Text('Music folders'),
            subtitle: Text(
              _musicFolders.isEmpty
                  ? 'Add folders Android does not index'
                  : '${_musicFolders.length} extra '
                        '${_musicFolders.length == 1 ? 'folder' : 'folders'}',
            ),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => _open('Music folders', _folders),
          ),
          ListTile(
            leading: _scanning
                ? const SizedBox.square(
                    dimension: 24,
                    child: CircularProgressIndicator(strokeWidth: 2.5),
                  )
                : const Icon(Icons.refresh_rounded),
            title: const Text('Rescan library'),
            subtitle: Text(
              _scanning
                  ? 'Scanning your phone and SD card...'
                  : 'Find new, moved or deleted songs',
            ),
            onTap: _scanning ? null : _rescan,
          ),
          ListTile(
            leading: const Icon(Icons.shuffle_rounded),
            title: const Text('Shuffle'),
            subtitle: Text(_smartShuffle.enabled ? 'Smart' : 'Random'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => _open('Shuffle', _shuffle),
          ),
          if (widget.equalizer case final equalizer?)
            ListTile(
              leading: const Icon(Icons.equalizer_rounded),
              title: const Text('Equalizer'),
              subtitle: Text(
                !AdvancedEq.instance.on
                    ? 'Off'
                    : AdvancedEq.instance.mode == EqMode.basic
                    ? 'Basic'
                    : 'Advanced, ${AdvancedEq.instance.bandCount} bands',
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () async {
                await Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => EqualizerPage(equalizer: equalizer),
                  ),
                );
                if (mounted) setState(() {});
              },
            ),
          ListTile(
            leading: const Icon(Icons.save_alt_rounded),
            title: const Text('Back up'),
            subtitle: const Text(
              'Save playlists, settings and stats to a file',
            ),
            onTap: _backUp,
          ),
          ListTile(
            leading: const Icon(Icons.settings_backup_restore_rounded),
            title: const Text('Restore backup'),
            subtitle: const Text('Replace everything with a saved backup'),
            onTap: _restore,
          ),
          ListenableBuilder(
            listenable: BulkDownload.instance,
            builder: (context, _) {
              final bulk = BulkDownload.instance;
              return ListTile(
                leading: const Icon(Icons.download_for_offline_outlined),
                title: const Text('Download covers and lyrics'),
                subtitle: Text(
                  bulk.running
                      ? 'Downloading: ${bulk.done} of ${bulk.total}'
                      : 'Fill in missing covers and lyrics for the library',
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () {
                  bulk.restore(widget.player.library);
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) =>
                          BulkDownloadPage(library: widget.player.library),
                    ),
                  );
                },
              );
            },
          ),
          SwitchListTile(
            secondary: const Icon(Icons.all_inclusive_rounded),
            title: const Text('Endless play'),
            subtitle: const Text(
              'When a list ends, keep playing similar songs from your library',
            ),
            value: _endless,
            onChanged: (on) async {
              setState(() => _endless = on);
              await widget.onEndlessChanged(on);
            },
          ),
          ListTile(
            leading: const Icon(Icons.queue_music_rounded),
            title: const Text('Queue'),
            subtitle: Text(_mode.title),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => _open('Queue', _queue),
          ),
          ListTile(
            leading: const Icon(Icons.tune_rounded),
            title: const Text('Advanced'),
            subtitle: const Text(
              'Themes, volume levelling, bit-perfect, lyrics folder, '
              'automatic backups, library checks',
            ),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => _open('Advanced', _advanced),
          ),
        ],
      ),
    );
  }

  /// Settings most people never need, on their own page.
  Widget _advanced(BuildContext context) {
    final themes = widget.themeController;
    // Its own route: redraws on [_changed], not with the Settings page.
    return ValueListenableBuilder(
      valueListenable: _changed,
      builder: (context, _, _) => ListView(
        children: [
          ListTile(
            leading: const Icon(Icons.colorize_rounded),
            title: const Text('Create theme'),
            subtitle: const Text(
              'Pick colors and fonts, down to the search bar and mini player',
            ),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => _editTheme(themes.preset),
          ),
          ListTile(
            leading: const Icon(Icons.volume_up_rounded),
            title: const Text('Volume levelling'),
            subtitle: Text(_levelling.title),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => _open('Volume levelling', _volumeLevelling),
          ),
          FutureBuilder(
            future: _bitPerfectSupported,
            builder: (context, supported) => supported.data != true
                ? const SizedBox.shrink()
                : ValueListenableBuilder(
                    valueListenable: widget.player.bitPerfectStatus,
                    builder: (context, status, _) => SwitchListTile(
                      secondary: const Icon(Icons.usb_rounded),
                      title: const Text('Bit-perfect USB output'),
                      subtitle: Text(_bitPerfectDetail(status)),
                      value: _bitPerfect,
                      onChanged: _toggleBitPerfect,
                    ),
                  ),
          ),
          ListTile(
            leading: const Icon(Icons.lyrics_outlined),
            title: const Text('Lyrics folder'),
            subtitle: Text(
              _lyricsFolder ??
                  'Not set. Pick a folder with .lrc files to use them.',
            ),
            trailing: _lyricsFolder == null
                ? const Icon(Icons.chevron_right_rounded)
                : IconButton(
                    tooltip: 'Stop using this folder',
                    onPressed: _clearLyricsFolder,
                    icon: const Icon(Icons.close_rounded),
                  ),
            onTap: _pickLyricsFolder,
          ),
          ListTile(
            leading: const Icon(Icons.translate_rounded),
            title: const Text('Translation languages'),
            subtitle: const Text('Delete downloaded language packs'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const TranslationModelsPage(),
              ),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.update_rounded),
            title: const Text('Automatic backups'),
            subtitle: Text(
              _backupFolder == null
                  ? 'Off. Pick a folder, ideally on the SD card, for a weekly backup.'
                  : 'Weekly to $_backupFolder, keeping the last $autoBackupKeep'
                        '${_lastBackup == null ? '' : '. Last: ${MaterialLocalizations.of(context).formatMediumDate(_lastBackup!)}'}',
            ),
            trailing: _backupFolder == null
                ? const Icon(Icons.chevron_right_rounded)
                : IconButton(
                    tooltip: 'Stop automatic backups',
                    onPressed: _stopAutoBackup,
                    icon: const Icon(Icons.close_rounded),
                  ),
            onTap: _pickBackupFolder,
          ),
          if (Theme.of(context).platform == TargetPlatform.android)
            ListenableBuilder(
              listenable: QualityScan.instance,
              builder: (context, _) {
                final scan = QualityScan.instance;
                final suspect = [
                  for (final song in QualityScan.losslessFiles(
                    widget.player.library,
                  ))
                    if (scan.qualityOf(song) case SpectrumQuality.fromLossy)
                      song,
                ].length;
                return ListTile(
                  leading: const Icon(Icons.verified_outlined),
                  title: const Text('Library quality scan'),
                  subtitle: Text(
                    scan.running
                        ? 'Scanning: ${scan.done} of ${scan.total}'
                        : scan.results.isEmpty
                        ? 'Find FLACs that were made from MP3s'
                        : '${scan.results.length} files checked · '
                              '$suspect probably from a lossy file',
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) =>
                          QualityScanPage(library: widget.player.library),
                    ),
                  ),
                );
              },
            ),
          ListTile(
            leading: const Icon(Icons.content_copy_rounded),
            title: const Text('Duplicates'),
            subtitle: const Text('Find the same song in several files'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: widget.onFindDuplicates,
          ),
        ],
      ),
    );
  }

  Widget _appearance(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
      children: [
        const SizedBox(height: 12),
        SegmentedButton<ThemeMode>(
          segments: const [
            ButtonSegment(
              value: ThemeMode.system,
              icon: Icon(Icons.brightness_auto_rounded),
              label: Text('System'),
            ),
            ButtonSegment(
              value: ThemeMode.light,
              icon: Icon(Icons.light_mode_rounded),
              label: Text('Light'),
            ),
            ButtonSegment(
              value: ThemeMode.dark,
              icon: Icon(Icons.dark_mode_rounded),
              label: Text('Dark'),
            ),
          ],
          selected: {widget.themeController.mode},
          onSelectionChanged: (selection) {
            widget.themeController.selectMode(selection.first);
          },
        ),
        const SizedBox(height: 18),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: widget.themeController.allThemes.length,
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            childAspectRatio: 1.25,
          ),
          itemBuilder: (context, index) {
            final preset = widget.themeController.allThemes[index];
            final selected = widget.themeController.preset.id == preset.id;
            return Semantics(
              button: true,
              selected: selected,
              label: '${preset.name} theme',
              child: InkWell(
                onTap: () => widget.themeController.selectPreset(preset),
                borderRadius: BorderRadius.circular(20),
                child: Ink(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: preset.background,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: selected
                          ? preset.primary
                          : preset.foreground.withValues(alpha: 0.2),
                      width: selected ? 3 : 1,
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          _ThemeDot(color: preset.primary),
                          const SizedBox(width: 6),
                          _ThemeDot(color: preset.secondary),
                          const Spacer(),
                          if (preset.isCustom)
                            IconButton(
                              tooltip: 'Edit ${preset.name}',
                              visualDensity: VisualDensity.compact,
                              onPressed: () => _editTheme(preset),
                              icon: Icon(
                                Icons.edit_rounded,
                                color: preset.foreground,
                                size: 20,
                              ),
                            ),
                          if (selected)
                            Icon(
                              Icons.check_circle_rounded,
                              color: preset.primary,
                              size: 20,
                            ),
                        ],
                      ),
                      // Shows the selected font in this theme's colors.
                      Text(
                        'Aa',
                        style: TextStyle(
                          color: preset.foreground,
                          fontSize: 26,
                        ),
                      ),
                      Text(
                        preset.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: preset.foreground,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
        const SizedBox(height: 18),
        OutlinedButton.icon(
          onPressed: () {
            _catalog = fetchThemeCatalog();
            _open('Get themes', _themeStore);
          },
          icon: const Icon(Icons.download_rounded),
          label: const Text('Get more themes'),
        ),
      ],
    );
  }

  Future<List<AppThemePreset>>? _catalog;

  Widget _themeStore(BuildContext context) {
    final themes = widget.themeController;
    return FutureBuilder(
      future: _catalog,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        final catalog = snapshot.data ?? const <AppThemePreset>[];
        // Installed themes stay removable even if the catalog dropped them.
        final shown = [
          ...catalog,
          ...themes.downloadedThemes.where(
            (theme) => catalog.every((item) => item.id != theme.id),
          ),
        ];
        return ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
          children: [
            if (snapshot.hasError)
              const Padding(
                padding: EdgeInsets.only(bottom: 16),
                child: Text(
                  'Could not load the theme catalog. Check your internet '
                  'connection and try again.',
                ),
              ),
            for (final preset in shown)
              Card(
                color: preset.background,
                child: ListTile(
                  leading: _ThemeDot(color: preset.primary),
                  title: Text(
                    preset.name,
                    style: TextStyle(
                      color: preset.foreground,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  subtitle: Text(
                    preset.brightness == Brightness.light ? 'Light' : 'Dark',
                    style: TextStyle(color: preset.secondary),
                  ),
                  trailing:
                      themes.downloadedThemes.any((t) => t.id == preset.id)
                      ? TextButton(
                          onPressed: () => themes.removeTheme(preset),
                          child: Text(
                            'Remove',
                            style: TextStyle(color: preset.primary),
                          ),
                        )
                      : FilledButton(
                          style: FilledButton.styleFrom(
                            backgroundColor: preset.primary,
                            foregroundColor: preset.background,
                          ),
                          onPressed: () async {
                            await themes.installTheme(preset);
                            await themes.selectPreset(preset);
                          },
                          child: const Text('Install'),
                        ),
                ),
              ),
          ],
        );
      },
    );
  }

  Future<void> _downloadFont(BuildContext context) async {
    final name = await pickGoogleFont(context);
    if (name == null || !context.mounted) return;
    final messenger = ScaffoldMessenger.of(context)
      ..showSnackBar(SnackBar(content: Text('Downloading ${name.trim()}...')));
    try {
      await widget.themeController.installFont(name.trim());
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('Installed ${name.trim()}')));
    } catch (_) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              'Could not download "${name.trim()}". Check the name on '
              'fonts.google.com and your internet connection.',
            ),
          ),
        );
    }
  }

  // Rebuilt by StatefulBuilder so the radio marks update inside the sub-page route.
  Widget _queue(BuildContext context) {
    return StatefulBuilder(
      builder: (context, setPageState) => ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
        children: [
          for (final mode in QueueMode.values)
            _ChoiceCard(
              selected: _mode == mode,
              title: Text(mode.title),
              body: Text(mode.description),
              onTap: () async {
                final saved = _select(mode);
                setPageState(() {});
                await saved;
              },
            ),
        ],
      ),
    );
  }

  Widget _volumeLevelling(BuildContext context) {
    return StatefulBuilder(
      builder: (context, setPageState) => ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
        children: [
          for (final mode in LevellingMode.values)
            _ChoiceCard(
              selected: _levelling == mode,
              title: Text(mode.title),
              body: Text(mode.description),
              onTap: () async {
                setState(() => _levelling = mode);
                setPageState(() {});
                await widget.onLevellingChanged(mode);
              },
            ),
        ],
      ),
    );
  }

  Widget _shuffle(BuildContext context) {
    return StatefulBuilder(
      builder: (context, setPageState) {
        void change(SmartShuffle shuffle) {
          setState(() => _smartShuffle = shuffle);
          setPageState(() {});
          widget.onSmartShuffleChanged(shuffle);
        }

        return ListView(
          padding: const EdgeInsets.symmetric(vertical: 12),
          children: [
            SwitchListTile(
              title: const Text('Smart shuffle'),
              subtitle: const Text(
                'Every song still plays, in a smarter order. Off is plain '
                'random. Turn shuffle on with the button on Now Playing.',
              ),
              value: _smartShuffle.enabled,
              onChanged: (enabled) => change(
                SmartShuffle(enabled: enabled, rules: _smartShuffle.rules),
              ),
            ),
            const Divider(),
            for (final rule in SmartShuffleRule.values)
              CheckboxListTile(
                title: Text(rule.title),
                subtitle: Text(rule.description),
                value: _smartShuffle.rules.contains(rule),
                onChanged: _smartShuffle.enabled
                    ? (ticked) => change(
                        SmartShuffle(
                          enabled: true,
                          rules: ticked == true
                              ? {..._smartShuffle.rules, rule}
                              : ({..._smartShuffle.rules}..remove(rule)),
                        ),
                      )
                    : null,
              ),
          ],
        );
      },
    );
  }

  Widget _lookAndFeel(BuildContext context) {
    final preview = waveformPeaks('preview', 40);
    final theme = Theme.of(context);
    void pick(LookOptions options) =>
        widget.themeController.selectLook(options);
    // Black like the now playing page's default, which the painter is drawn for.
    Widget miniPlayer(LookOptions options) => Container(
      height: 56,
      padding: const EdgeInsets.all(8),
      color: Colors.black,
      child: Row(
        children: [
          ClipPath(
            clipper: ArtShapeClipper(
              options.playerLayout == PlayerLayout.vinyl
                  ? ArtShape.circle
                  : options.artShape,
            ),
            child: Container(width: 40, height: 40, color: Colors.white70),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: CustomPaint(
              size: const Size.fromHeight(40),
              painter: _WaveformPainter(
                style: options.seekBar,
                peaks: preview,
                progress: 0.4,
              ),
            ),
          ),
        ],
      ),
    );
    return ValueListenableBuilder(
      valueListenable: lookOptions,
      builder: (context, current, _) => ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
        children: [
          Text('Looks', style: theme.textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(
            'A look sets everything below at once; change any part after.',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          for (final look in looks)
            _ChoiceCard(
              selected: look.options == current,
              title: Text(look.name),
              body: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(look.description),
                  const SizedBox(height: 10),
                  miniPlayer(look.options),
                ],
              ),
              onTap: () => pick(look.options),
            ),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.copy_rounded),
                  label: const Text('Copy look'),
                  onPressed: () async {
                    await Clipboard.setData(
                      ClipboardData(text: lookCode(current)),
                    );
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Look code copied; paste it anywhere.'),
                        ),
                      );
                    }
                  },
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.content_paste_rounded),
                  label: const Text('Paste look'),
                  onPressed: () async {
                    final text = (await Clipboard.getData('text/plain'))?.text;
                    final pasted = text == null ? null : lookFromCode(text);
                    if (pasted != null) pick(pasted);
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            pasted == null
                                ? 'No look code on the clipboard.'
                                : 'Look applied.',
                          ),
                        ),
                      );
                    }
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),
          Text('Customize', style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          miniPlayer(current),
          for (final (heading, values) in lookChoices) ...[
            const SizedBox(height: 20),
            Text(heading, style: theme.textTheme.labelLarge),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final value in values)
                  ChoiceChip(
                    label: Text(lookTitle(value)),
                    selected: current.choices.contains(value),
                    onSelected: (_) => pick(current.withValue(value)),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              lookLabels[current.choices.firstWhere(
                    (choice) => choice.runtimeType == values.first.runtimeType,
                  )]!
                  .$2,
              style: theme.textTheme.bodySmall,
            ),
          ],
          const SizedBox(height: 20),
          Text('Extras', style: theme.textTheme.labelLarge),
          for (final extra in LookExtra.values)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(lookTitle(extra)),
              subtitle: Text(lookLabels[extra]!.$2),
              value: current.has(extra),
              onChanged: (on) async {
                if (extra == LookExtra.visualizer &&
                    on &&
                    !await MusicLibrary.requestAudioCapture()) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text(
                          'The visualizer needs the audio permission.',
                        ),
                      ),
                    );
                  }
                  return;
                }
                pick(lookOptions.value.withValue(extra, on: on));
              },
            ),
        ],
      ),
    );
  }

  // StatefulBuilder: the sub-page route does not rebuild with this State.
  Widget _folders(BuildContext context) {
    return StatefulBuilder(
      builder: (context, setPageState) {
        Future<void> change(Future<void> Function() action) async {
          await action();
          await _refreshFolders();
          setPageState(() {});
          await _rescan(reindex: false);
        }

        return ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
          children: [
            Text(
              'Nova already finds every song Android has indexed on your '
              'phone and SD card. Add a folder here to also include music '
              'Android skips, such as folders with a .nomedia file.',
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            for (final folder in _musicFolders)
              Card(
                child: ListTile(
                  leading: const Icon(Icons.folder_rounded),
                  title: Text(folder.name),
                  trailing: IconButton(
                    tooltip: 'Remove folder',
                    onPressed: () => change(
                      () => MusicLibrary().removeMusicFolder(folder.uri),
                    ),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ),
              ),
            const SizedBox(height: 8),
            FilledButton.icon(
              onPressed: () => change(() async {
                await MusicLibrary().addMusicFolder();
              }),
              icon: const Icon(Icons.create_new_folder_outlined),
              label: const Text('Add folder'),
            ),
          ],
        );
      },
    );
  }

  Widget _fonts(BuildContext context) {
    final themes = widget.themeController;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
      children: [
        for (final font in themes.allFonts)
          _ChoiceCard(
            selected: themes.font.id == font.id,
            trailing: themes.downloadedFonts.contains(font)
                ? IconButton(
                    tooltip: 'Remove ${font.name}',
                    onPressed: () => themes.removeFont(font),
                    icon: const Icon(Icons.delete_outline_rounded),
                  )
                : null,
            // 'Roboto' is Android's platform font, so System previews as itself.
            title: Text(
              font.name,
              style: TextStyle(fontFamily: font.family ?? 'Roboto'),
            ),
            body: Text(
              'The quick brown fox jumps over the lazy dog. 0123456789',
              style: TextStyle(fontFamily: font.family ?? 'Roboto'),
            ),
            onTap: () => themes.selectFont(font),
          ),
        OutlinedButton.icon(
          onPressed: () => _downloadFont(context),
          icon: const Icon(Icons.download_rounded),
          label: const Text('Download a font'),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: () => _catalogFonts(context),
          icon: const Icon(Icons.font_download_outlined),
          label: const Text('Fonts from Typographic Systems'),
        ),
      ],
    );
  }

  /// Fonts from fonts/catalog.json, fetched when the sheet opens.
  Future<void> _catalogFonts(BuildContext context) {
    final themes = widget.themeController;
    final catalog = fetchFontCatalog();
    return showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: FutureBuilder<List<CatalogFont>>(
          future: catalog,
          builder: (sheet, snapshot) {
            if (snapshot.hasError) {
              return const ListTile(
                leading: Icon(Icons.cloud_off_rounded),
                title: Text('Could not load the list. Check your connection.'),
              );
            }
            final fonts = snapshot.data;
            if (fonts == null) {
              return const Padding(
                padding: EdgeInsets.all(32),
                child: Center(child: CircularProgressIndicator()),
              );
            }
            return ListView(
              shrinkWrap: true,
              children: [
                for (final font in fonts)
                  ListTile(
                    leading: const Icon(Icons.text_fields_rounded),
                    title: Text(font.name),
                    subtitle: Text('${font.by} · ${font.license}'),
                    trailing: themes.allFonts.any((f) => f.name == font.name)
                        ? const Icon(Icons.check_rounded)
                        : const Icon(Icons.download_rounded),
                    onTap: () async {
                      Navigator.pop(sheet);
                      final messenger = ScaffoldMessenger.of(context)
                        ..showSnackBar(
                          SnackBar(
                            content: Text('Downloading ${font.name}...'),
                          ),
                        );
                      try {
                        await themes.installFont(
                          font.name,
                          download: () => downloadCatalogFont(font),
                        );
                        messenger
                          ..hideCurrentSnackBar()
                          ..showSnackBar(
                            SnackBar(content: Text('Installed ${font.name}')),
                          );
                      } catch (_) {
                        messenger
                          ..hideCurrentSnackBar()
                          ..showSnackBar(
                            SnackBar(
                              content: Text(
                                'Could not download ${font.name}. '
                                'Check your connection.',
                              ),
                            ),
                          );
                      }
                    },
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _sizes(BuildContext context) {
    final themes = widget.themeController;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
      children: [
        for (final entry in textScales.entries)
          _ChoiceCard(
            selected: themes.textScale == entry.value,
            title: Text(entry.key),
            body: Text('${(entry.value * 100).round()}% of the normal size'),
            onTap: () => themes.selectTextScale(entry.value),
          ),
      ],
    );
  }
}

class _ChoiceCard extends StatelessWidget {
  const _ChoiceCard({
    required this.selected,
    required this.title,
    required this.body,
    required this.onTap,
    this.trailing,
  });

  final bool selected;
  final Widget title;
  final Widget body;
  final VoidCallback onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Semantics(
        button: true,
        selected: selected,
        child: Card(
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    selected
                        ? Icons.radio_button_checked_rounded
                        : Icons.radio_button_unchecked_rounded,
                    color: selected ? colors.primary : colors.onSurfaceVariant,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        DefaultTextStyle.merge(
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                          child: title,
                        ),
                        const SizedBox(height: 6),
                        DefaultTextStyle.merge(
                          style: TextStyle(color: colors.onSurfaceVariant),
                          child: body,
                        ),
                      ],
                    ),
                  ),
                  ?trailing,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ThemeDot extends StatelessWidget {
  const _ThemeDot({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 18,
      height: 18,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }
}
