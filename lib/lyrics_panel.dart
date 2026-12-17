part of 'music_home_page.dart';

/// Lyrics below the player controls; synced (LRC) lyrics follow playback.
class _LyricsPanel extends StatefulWidget {
  const _LyricsPanel({required this.controller, required this.song});

  final PlayerController controller;
  final Song song;

  @override
  State<_LyricsPanel> createState() => _LyricsPanelState();
}

class _LyricsPanelState extends State<_LyricsPanel> {
  final _headerKey = GlobalKey();
  late Future<List<LyricLine>> _lines;
  List<GlobalKey> _keys = const [];
  int _active = -1;
  bool _downloading = false;

  /// How much later than their timestamps the lines are shown; saved per song.
  Duration _offset = Duration.zero;

  void _shift(int milliseconds) {
    setState(() => _offset += Duration(milliseconds: milliseconds));
    SettingsStore().saveLyricsOffset(widget.song, _offset);
  }

  /// Latin letters under each line, while they are shown.
  List<String>? _latin;
  bool _romanizing = false;

  /// Lines ticked for a shared card; null when not picking.
  Set<int>? _picked;

  Future<void> _romanize(List<LyricLine> lines) async {
    if (_latin != null) {
      setState(() => _latin = null);
      return;
    }
    final song = widget.song;
    final texts = [for (final line in lines) line.text];
    setState(() => _romanizing = true);
    List<String>? latin;
    String? message;
    try {
      latin = await MusicLibrary().romanize(texts);
      if (latin == null) {
        message = 'Showing Latin letters needs Android 10 or newer.';
      } else if (listEquals(latin, texts)) {
        latin = null;
        message = 'These lyrics are already in Latin letters.';
      }
    } catch (_) {
      message = 'Could not convert these lyrics.';
    }
    if (!mounted) return;
    setState(() {
      _romanizing = false;
      if (widget.song.id == song.id) _latin = latin;
    });
    if (message != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  void _pickLine(int index) {
    final picked = _picked!;
    final fits = togglePickedLine(picked, index);
    setState(() {});
    if (!fits) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('A card fits $maxPickedLines lines.')),
        );
    }
  }

  Future<void> _showCard(List<LyricLine> lines) async {
    final picked = _picked!.toList()..sort();
    await showDialog<void>(
      context: context,
      builder: (_) => _LyricsCardDialog(
        song: widget.song,
        lines: [for (final i in picked) lines[i].text],
      ),
    );
    if (mounted) setState(() => _picked = null);
  }

  /// English under each line, while the translation is shown.
  List<String>? _english;
  bool _translating = false;

  /// Shows English under each line, or hides it again.
  Future<void> _translate(List<LyricLine> lines) async {
    if (_english != null) {
      setState(() => _english = null);
      return;
    }
    final song = widget.song;
    setState(() => _translating = true);
    List<String>? english;
    String? message;
    try {
      final library = MusicLibrary();
      // A saved translation first: no model work, nothing downloaded.
      final saved = await library.loadStoredTranslation(song);
      english = saved == null ? null : readTranslation(lines, saved);
      if (english == null) {
        final result = await translateLyrics(lines);
        english = result.english;
        if (english != null) {
          await library.saveTranslation(song, translationLrc(lines, english));
        }
        message = switch (result.reason) {
          NoTranslation.english => 'These lyrics are already in English.',
          NoTranslation.romanized =>
            'These lyrics are written in Latin letters (like romaji), which '
                'cannot be translated on the phone.',
          NoTranslation.unknownLanguage =>
            'Could not tell which language these lyrics are in.',
          null => null,
        };
      }
    } catch (_) {
      message =
          'Translation failed. The first time, each language needs internet '
          'to download (about 30 MB).';
    }
    if (!mounted) return;
    setState(() {
      _translating = false;
      if (widget.song.id == song.id) _english = english;
    });
    if (message != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> _edit(List<LyricLine> lines) async {
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => LyricsEditorPage(
          song: widget.song,
          controller: widget.controller,
          lines: lines,
        ),
      ),
    );
    if (saved == true && mounted) setState(_load);
  }

  /// Looks the song up on the lyrics sites and shows what it finds.
  Future<void> _download() async {
    final song = widget.song;
    setState(() => _downloading = true);
    String? message;
    try {
      final lyrics = await fetchLyrics(song);
      if (lyrics == null) {
        message = 'No lyrics found for this song.';
      } else {
        await MusicLibrary().saveDownloadedLyrics(song, lyrics);
      }
    } catch (_) {
      message = 'Could not reach the lyrics sites. Check your connection.';
    }
    if (!mounted) return;
    setState(() {
      _downloading = false;
      if (message == null && widget.song.id == song.id) _load();
    });
    if (message != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(_LyricsPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.song.id != widget.song.id) _load();
  }

  void _load() {
    _active = -1;
    _english = null;
    _latin = null;
    _picked = null;
    late final Future<List<LyricLine>> lines;
    lines =
        (
          MusicLibrary().loadLyrics(widget.song),
          SettingsStore().loadLyricsOffset(widget.song),
        ).wait.then((loaded) {
          final (raw, offset) = loaded;
          final parsed = raw == null ? const <LyricLine>[] : parseLyrics(raw);
          // An older load finishing last (shuffle can switch songs and back) must
          // not replace the keys or offset of the lines on screen.
          if (identical(_lines, lines)) {
            _keys = List.generate(parsed.length, (_) => GlobalKey());
            _offset = offset;
          }
          return parsed;
        });
    _lines = lines;
  }

  /// Scrolls the page to keep the active line near the top third, but only once
  /// the user has scrolled down to the lyrics and is not touching the screen.
  void _reveal(int index) {
    final position = Scrollable.maybeOf(context)?.position;
    final line = _keys[index].currentContext?.findRenderObject();
    final header = _headerKey.currentContext?.findRenderObject();
    if (position == null || line == null || header == null) return;
    if (position.isScrollingNotifier.value) return;
    final viewport = RenderAbstractViewport.of(line);
    final lyricsTop = viewport.getOffsetToReveal(header, 0).offset;
    if (position.pixels < lyricsTop - position.viewportDimension / 2) return;
    final target = viewport.getOffsetToReveal(line, 0.3).offset;
    position.animateTo(
      target.clamp(position.minScrollExtent, position.maxScrollExtent),
      duration: const Duration(milliseconds: 350),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<LyricLine>>(
      future: _lines,
      builder: (context, snapshot) {
        // FutureBuilder keeps the previous song's lines while the next loads.
        final lines = snapshot.connectionState == ConnectionState.done
            ? snapshot.data
            : null;
        if (lines == null) return const SizedBox(height: 48);
        if (lines.isEmpty) {
          return Row(
            children: [
              Expanded(
                child: Text(
                  'No lyrics found for this song',
                  style: TextStyle(color: _fg(context, 0.38), fontSize: 12),
                ),
              ),
              TextButton.icon(
                onPressed: _downloading ? null : _download,
                icon: _downloading
                    ? const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.download_rounded, size: 18),
                label: const Text('Download lyrics'),
              ),
              IconButton(
                tooltip: 'Write lyrics',
                onPressed: () => _edit(lines),
                icon: const Icon(Icons.edit_note_rounded),
              ),
            ],
          );
        }
        final synced = lines.first.time != null;
        return StreamBuilder<Duration>(
          stream: synced
              ? widget.controller.player.positionStream
              : const Stream.empty(),
          builder: (context, position) {
            final active = synced
                ? activeLyricIndex(
                    lines,
                    (position.data ?? Duration.zero) - _offset,
                  )
                : -1;
            if (active != _active) {
              _active = active;
              if (active >= 0) {
                WidgetsBinding.instance.addPostFrameCallback(
                  (_) => _reveal(active),
                );
              }
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      'LYRICS',
                      key: _headerKey,
                      style: const TextStyle(fontSize: 12, letterSpacing: 2.4),
                    ),
                    const Spacer(),
                    if (synced) ...[
                      IconButton(
                        tooltip: 'Lyrics earlier',
                        visualDensity: VisualDensity.compact,
                        onPressed: () => _shift(-500),
                        icon: const Icon(Icons.remove_rounded, size: 18),
                      ),
                      Text(
                        '${_offset.isNegative ? '' : '+'}'
                        '${(_offset.inMilliseconds / 1000).toStringAsFixed(1)}s',
                        style: const TextStyle(fontSize: 12),
                      ),
                      IconButton(
                        tooltip: 'Lyrics later',
                        visualDensity: VisualDensity.compact,
                        onPressed: () => _shift(500),
                        icon: const Icon(Icons.add_rounded, size: 18),
                      ),
                    ],
                  ],
                ),
                if (_picked case final picked?)
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Tap up to $maxPickedLines lines',
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                      TextButton(
                        onPressed: () => setState(() => _picked = null),
                        child: const Text('Cancel'),
                      ),
                      TextButton(
                        onPressed: picked.isEmpty
                            ? null
                            : () => _showCard(lines),
                        child: const Text('Next'),
                      ),
                    ],
                  )
                else
                  Wrap(
                    children: [
                      TextButton.icon(
                        onPressed: _translating
                            ? null
                            : () => _translate(lines),
                        icon: _translating
                            ? const SizedBox.square(
                                dimension: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.translate_rounded, size: 18),
                        label: Text(
                          _translating
                              ? 'Translating...'
                              : _english == null
                              ? 'Translate'
                              : 'Original only',
                        ),
                      ),
                      if (Theme.of(context).platform ==
                          TargetPlatform.android) ...[
                        TextButton.icon(
                          onPressed: _romanizing
                              ? null
                              : () => _romanize(lines),
                          icon: const Icon(Icons.abc_rounded, size: 18),
                          label: Text(
                            _latin == null ? 'Latin letters' : 'Hide letters',
                          ),
                        ),
                        TextButton.icon(
                          onPressed: () => setState(() => _picked = {}),
                          icon: const Icon(Icons.ios_share_rounded, size: 18),
                          label: const Text('Share'),
                        ),
                      ],
                      TextButton.icon(
                        onPressed: () => _edit(lines),
                        icon: const Icon(Icons.edit_note_rounded, size: 18),
                        label: Text(synced ? 'Edit' : 'Edit and time'),
                      ),
                    ],
                  ),
                const SizedBox(height: 16),
                for (var i = 0; i < lines.length; i++)
                  InkWell(
                    key: _keys[i],
                    onTap: _picked != null
                        ? () => _pickLine(i)
                        : lines[i].time == null
                        ? null
                        : () => widget.controller.player.seek(
                            Duration(
                              milliseconds: math.max(
                                0,
                                (lines[i].time! + _offset).inMilliseconds,
                              ),
                            ),
                          ),
                    child: Container(
                      // Short lines are easy to miss when picking by text width.
                      width: _picked == null ? null : double.infinity,
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      color: _picked?.contains(i) ?? false
                          ? _fg(context, 0.24)
                          : null,
                      child: AnimatedDefaultTextStyle(
                        duration: const Duration(milliseconds: 250),
                        style: TextStyle(
                          fontFamily:
                              ThemedPart.styleOf(
                                context,
                                ThemePart.lyrics,
                              )?.font ??
                              'JetBrainsMonoNF',
                          fontSize: 20,
                          height: 1.35,
                          fontWeight: i == active
                              ? FontWeight.w700
                              : FontWeight.w400,
                          color: !synced || i == active
                              ? _fg(context)
                              : i < active
                              ? _fg(context, 0.54)
                              : _fg(context, 0.30),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(lines[i].text.isEmpty ? '♪' : lines[i].text),
                            if (_latin?[i] case final latin?
                                when latin != lines[i].text)
                              Text(
                                latin,
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w400,
                                ),
                              ),
                            if (_english?[i] case final english?
                                when english.isNotEmpty)
                              Text(
                                english,
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w400,
                                  fontStyle: FontStyle.italic,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                // Room for the last lines to scroll up to the reading position.
                SizedBox(height: MediaQuery.sizeOf(context).height * 0.35),
              ],
            );
          },
        );
      },
    );
  }
}

/// Preview of a shareable card with the picked lyrics.
class _LyricsCardDialog extends StatefulWidget {
  const _LyricsCardDialog({required this.song, required this.lines});

  final Song song;
  final List<String> lines;

  @override
  State<_LyricsCardDialog> createState() => _LyricsCardDialogState();
}

class _LyricsCardDialogState extends State<_LyricsCardDialog> {
  final _cardKey = GlobalKey();
  bool _sharing = false;

  Future<void> _share() async {
    setState(() => _sharing = true);
    try {
      final card =
          _cardKey.currentContext!.findRenderObject() as RenderRepaintBoundary;
      final image = await card.toImage(pixelRatio: 3);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      await MusicLibrary().shareImage(png!.buffer.asUint8List());
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (!mounted) return;
      setState(() => _sharing = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not share the card.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final song = widget.song;
    return Dialog(
      insetPadding: const EdgeInsets.all(20),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            RepaintBoundary(
              key: _cardKey,
              child: ColoredBox(
                color: const Color(0xFF0D0D0D),
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final line in widget.lines)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: Text(
                            line.isEmpty ? '♪' : line,
                            style: const TextStyle(
                              // The card is dark in every theme.
                              color: Colors.white,
                              fontSize: 20,
                              height: 1.35,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          _DeviceArtwork(song: song, size: 48),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  song.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(color: Colors.white),
                                ),
                                Text(
                                  song.artist,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white54,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
            OverflowBar(
              alignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Cancel'),
                ),
                TextButton.icon(
                  onPressed: _sharing ? null : _share,
                  icon: const Icon(Icons.ios_share_rounded, size: 18),
                  label: const Text('Share'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
