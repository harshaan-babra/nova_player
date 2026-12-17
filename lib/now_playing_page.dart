part of 'music_home_page.dart';

class MiniPlayer extends StatelessWidget {
  const MiniPlayer({
    super.key,
    required this.controller,
    required this.onTap,
    this.floating = false,
  });

  final PlayerController controller;
  final VoidCallback onTap;

  /// A rounded, raised card over the list instead of a bar across the bottom.
  final bool floating;

  @override
  Widget build(BuildContext context) =>
      ThemedPart(ThemePart.miniPlayer, child: Builder(builder: _build));

  Widget _build(BuildContext context) {
    final song = controller.currentSong!;
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.surfaceContainerHigh,
      elevation: floating ? 6 : 0,
      shape: floating
          ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(20))
          : null,
      clipBehavior: floating ? Clip.antiAlias : Clip.none,
      child: InkWell(
        onTap: onTap,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ThemedPart(
              ThemePart.progressBar,
              child: StreamBuilder<Duration>(
                stream: controller.player.positionStream,
                builder: (context, snapshot) {
                  final position = snapshot.data ?? Duration.zero;
                  final duration = controller.player.duration ?? song.duration;
                  final progress = duration.inMilliseconds == 0
                      ? 0.0
                      : (position.inMilliseconds / duration.inMilliseconds)
                            .clamp(0.0, 1.0);
                  final look = lookOptions.value;
                  if (!look.has(LookExtra.miniProgress)) {
                    return LinearProgressIndicator(
                      value: progress,
                      minHeight: 1,
                    );
                  }
                  return FutureBuilder<List<double>?>(
                    future: MusicLibrary.waveform(song, 72),
                    builder: (context, bars) => Padding(
                      padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
                      child: CustomPaint(
                        size: const Size.fromHeight(14),
                        painter: _WaveformPainter(
                          style: look.seekBar,
                          peaks: bars.data ?? waveformPeaks(song.id, 72),
                          progress: progress.toDouble(),
                          color: Theme.of(context).colorScheme.onSurface,
                          phase: position.inMilliseconds / 1000 * 2 * math.pi,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          song.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w500),
                        ),
                        Text(
                          song.artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: colors.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: controller.player.playing ? 'Pause' : 'Play',
                    onPressed: controller.togglePlay,
                    icon: Icon(
                      controller.player.playing
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Next',
                    onPressed: controller.next,
                    icon: const Icon(Icons.skip_next_rounded),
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

class NowPlayingPage extends StatelessWidget {
  const NowPlayingPage({super.key, required this.controller});

  final PlayerController controller;

  static const _monochrome = ColorScheme.dark(
    primary: Colors.white,
    onPrimary: Colors.black,
    secondary: Colors.white,
    onSecondary: Colors.black,
    surface: Colors.black,
    onSurface: Colors.white,
    surfaceContainer: Color(0xFF0D0D0D),
    surfaceContainerHigh: Color(0xFF171717),
    onSurfaceVariant: Color(0xFFAFAFAF),
    outline: Color(0xFF5C5C5C),
    // Tonal buttons (the pill controls' previous and next): grey, not white.
    secondaryContainer: Color(0x33FFFFFF),
    onSecondaryContainer: Colors.white,
  );

  /// White on the dark backgrounds; the app's own theme on [PlayerBackground.theme].
  static ThemeData themeFor(BuildContext context, LookOptions look) {
    const clearBar = AppBarTheme(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
    );
    if (look.background == PlayerBackground.theme) {
      final base = Theme.of(context);
      return base.copyWith(
        scaffoldBackgroundColor: Colors.transparent,
        appBarTheme: base.appBarTheme.copyWith(
          backgroundColor: Colors.transparent,
          surfaceTintColor: Colors.transparent,
        ),
      );
    }
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: _monochrome,
      scaffoldBackgroundColor: Colors.transparent,
      fontFamily: 'JetBrainsMonoNF',
      extensions: Theme.of(context).extensions.values,
      appBarTheme: clearBar.copyWith(foregroundColor: Colors.white),
      sliderTheme: const SliderThemeData(inactiveTrackColor: Colors.white24),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: lookOptions,
      builder: (context, look, _) => Theme(
        data: themeFor(context, look),
        child: AnimatedBuilder(
          animation: controller,
          builder: (context, _) => _build(context, look),
        ),
      ),
    );
  }

  Widget _build(BuildContext context, LookOptions look) {
    final song = controller.currentSong;
    if (song == null) return const SizedBox.shrink();
    final screen = MediaQuery.sizeOf(context);
    // Landscape: artwork and controls on the left, lyrics on the right.
    final wide = screen.width > screen.height;
    final centered = look.titleAlign == TitleAlign.center;
    final layout = look.playerLayout;
    Widget art(double size) => switch (layout) {
      PlayerLayout.vinyl => _SpinningRecord(
        controller: controller,
        child: _DeviceArtwork(song: song, size: size, shape: ArtShape.circle),
      ),
      PlayerLayout.fullBleed => _DeviceArtwork(
        song: song,
        size: size,
        shape: ArtShape.square,
      ),
      _ => _DeviceArtwork(song: song, size: size, shape: look.artShape),
    };
    final playerSection = <Widget>[
      if (look.has(LookExtra.visualizer) && !wide) ...[
        _VisualizerStrip(controller: controller),
        const SizedBox(height: 16),
      ],
      ThemedPart(
        ThemePart.nowPlaying,
        child: Row(
          children: [
            // Balances the favourite button, so centered text is truly centered.
            if (centered) const SizedBox(width: 48),
            Expanded(
              child: Text(
                song.title,
                maxLines: wide ? 1 : 2,
                overflow: TextOverflow.ellipsis,
                textAlign: centered ? TextAlign.center : TextAlign.start,
                style: Theme.of(context).textTheme.headlineSmall,
              ),
            ),
            _FavouriteButton(song: song),
          ],
        ),
      ),
      const SizedBox(height: 8),
      ThemedPart(
        ThemePart.nowPlaying,
        child: Builder(
          builder: (context) => DefaultTextStyle.merge(
            style: TextStyle(color: _fg(context, 0.69)),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            child: Row(
              mainAxisAlignment: centered
                  ? MainAxisAlignment.center
                  : MainAxisAlignment.start,
              children: [
                Flexible(
                  child: InkWell(
                    onTap: () => openSongsWhere(
                      context,
                      controller,
                      song.artist,
                      (other) => other.artist == song.artist,
                    ),
                    child: Text(song.artist),
                  ),
                ),
                const Text('  /  '),
                Flexible(
                  child: InkWell(
                    onTap: () => openSongsWhere(
                      context,
                      controller,
                      song.album,
                      song.sameAlbum,
                    ),
                    child: Text(song.album),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      const SizedBox(height: 8),
      _QualityLabel(
        controller: controller,
        song: song,
        alignment: centered ? Alignment.center : Alignment.centerLeft,
      ),
      _RatingStars(song: song, centered: centered),
      SizedBox(height: wide ? 0 : 8),
      ThemedPart(
        ThemePart.progressBar,
        child: _WaveformSeekBar(
          controller: controller,
          song: song,
          height: wide ? 36 : 72,
        ),
      ),
      SizedBox(height: wide ? 4 : 22),
      ThemedPart(
        ThemePart.playerControls,
        child: _PlayerControls(
          controller: controller,
          style: look.controls,
          wide: wide,
        ),
      ),
      if (look.has(LookExtra.volumeSlider)) ...[
        const SizedBox(height: 12),
        const _VolumeSlider(),
      ],
    ];
    final playerTheme = Theme.of(context);
    final Widget body;
    if (wide) {
      body = Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // The artwork takes whatever height the controls leave.
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 12, 8),
              child: Column(
                children: [
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, box) => Center(
                        child: art(math.min(box.maxWidth, box.maxHeight)),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  ...playerSection,
                ],
              ),
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(12, 12, 24, 20),
              child: ThemedPart(
                ThemePart.lyrics,
                child: _LyricsPanel(controller: controller, song: song),
              ),
            ),
          ),
        ],
      );
    } else if (layout == PlayerLayout.fullBleed) {
      body = SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 28),
        child: Column(
          children: [
            // Fades the art's lower edge into whatever background is chosen.
            ShaderMask(
              blendMode: BlendMode.dstIn,
              shaderCallback: (rect) => const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Colors.black, Colors.black, Colors.transparent],
                stops: [0, 0.6, 1],
              ).createShader(rect),
              child: Stack(
                children: [
                  art(screen.width),
                  // Keeps the app bar readable over light covers.
                  Container(
                    height: 160,
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Color(0x99000000), Colors.transparent],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Column(
                children: [
                  ...playerSection,
                  const SizedBox(height: 40),
                  ThemedPart(
                    ThemePart.lyrics,
                    child: _LyricsPanel(controller: controller, song: song),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    } else {
      final artSize = switch (layout) {
        PlayerLayout.centeredCard => math.min(screen.width - 112, 300.0),
        PlayerLayout.vinyl => math.min(screen.width - 72, 340.0),
        _ => math.min(screen.width - 48, 380.0),
      };
      body = SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 20, 24, 28),
        child: Column(
          children: [
            if (layout == PlayerLayout.centeredCard) const SizedBox(height: 28),
            art(artSize),
            SizedBox(height: layout == PlayerLayout.centeredCard ? 44 : 30),
            ...playerSection,
            const SizedBox(height: 40),
            ThemedPart(
              ThemePart.lyrics,
              child: _LyricsPanel(controller: controller, song: song),
            ),
          ],
        ),
      );
    }
    return Stack(
      children: [
        Positioned.fill(
          child: _PlayerBackdrop(song: song, background: look.background),
        ),
        Scaffold(
          extendBodyBehindAppBar: layout == PlayerLayout.fullBleed && !wide,
          appBar: AppBar(
            title: const Text(
              'NOW PLAYING',
              style: TextStyle(fontSize: 12, letterSpacing: 2.4),
            ),
            centerTitle: true,
            actions: [
              if (look.has(LookExtra.lyricsBackdrop))
                IconButton(
                  tooltip: 'Lyrics',
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => Theme(
                        data: playerTheme,
                        child: _LyricsScreen(controller: controller),
                      ),
                    ),
                  ),
                  icon: const Icon(Icons.lyrics_outlined),
                ),
              if (controller.speed != 1 || controller.pitch != 1)
                TextButton(
                  onPressed: () => _showPlaybackSheet(context, controller),
                  child: Text('${controller.speed.toStringAsFixed(2)}×'),
                )
              else
                IconButton(
                  tooltip: 'Speed and pitch',
                  onPressed: () => _showPlaybackSheet(context, controller),
                  icon: const Icon(Icons.speed_rounded),
                ),
              if (controller.sleepRemaining case final left?
                  when controller.sleepTimerOn)
                TextButton.icon(
                  onPressed: () => _showSleepSheet(context, controller),
                  icon: const Icon(Icons.bedtime_rounded, size: 18),
                  label: Text(_clockLabel(left)),
                )
              else
                IconButton(
                  tooltip: 'Sleep timer',
                  onPressed: () => _showSleepSheet(context, controller),
                  icon: const Icon(Icons.bedtime_outlined),
                ),
              IconButton(
                tooltip: 'Queue',
                onPressed: () => showQueueSheet(context, controller),
                icon: Badge.count(
                  count: controller.upcomingQueue.length,
                  isLabelVisible: controller.upcomingQueue.isNotEmpty,
                  child: const Icon(Icons.queue_music_rounded),
                ),
              ),
            ],
          ),
          body: SafeArea(top: false, child: body),
        ),
      ],
    );
  }
}

/// Bars that move with what the player is outputting, from Android's visualizer.
class _VisualizerStrip extends StatefulWidget {
  const _VisualizerStrip({required this.controller});

  final PlayerController controller;

  @override
  State<_VisualizerStrip> createState() => _VisualizerStripState();
}

class _VisualizerStripState extends State<_VisualizerStrip> {
  StreamSubscription<int?>? _session;
  StreamSubscription<List<double>>? _levels;
  List<double> _bands = const [];

  @override
  void initState() {
    super.initState();
    // The session changes when the player rebuilds its output; follow it.
    _session = widget.controller.player.androidAudioSessionIdStream.listen((
      id,
    ) {
      _levels?.cancel();
      _levels = id == null
          ? null
          : MusicLibrary.visualizer(id).listen(
              (bands) => setState(() {
                // Falls slowly and jumps up fast, so bars don't flicker.
                _bands = [
                  for (var i = 0; i < bands.length; i++)
                    math.max(
                      bands[i],
                      i < _bands.length ? _bands[i] * 0.8 : 0.0,
                    ),
                ];
              }),
              onError: (Object _) {},
            );
    });
  }

  @override
  void dispose() {
    _session?.cancel();
    _levels?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 48,
      width: double.infinity,
      child: CustomPaint(painter: _BandsPainter(_bands, _fg(context, 0.7))),
    );
  }
}

class _BandsPainter extends CustomPainter {
  const _BandsPainter(this.bands, this.color);

  final List<double> bands;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (bands.isEmpty) return;
    final step = size.width / bands.length;
    final paint = Paint()
      ..color = color
      ..strokeWidth = step * 0.55
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < bands.length; i++) {
      final x = step * (i + 0.5);
      final height = math.max(2.0, bands[i] * size.height);
      canvas.drawLine(
        Offset(x, size.height),
        Offset(x, size.height - height),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_BandsPainter oldDelegate) =>
      oldDelegate.bands != bands || oldDelegate.color != color;
}

/// Lyrics alone, full screen, over the blurred cover.
class _LyricsScreen extends StatelessWidget {
  const _LyricsScreen({required this.controller});

  final PlayerController controller;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final song = controller.currentSong;
        if (song == null) return const SizedBox.shrink();
        return Stack(
          children: [
            Positioned.fill(
              child: _PlayerBackdrop(
                song: song,
                background: PlayerBackground.blurredArt,
              ),
            ),
            Scaffold(
              appBar: AppBar(
                title: Text(song.title, overflow: TextOverflow.ellipsis),
              ),
              body: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(24, 8, 24, 40),
                child: ThemedPart(
                  ThemePart.lyrics,
                  child: _LyricsPanel(controller: controller, song: song),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// What sits behind the player: plain, tinted by the cover, or the blurred cover.
class _PlayerBackdrop extends StatelessWidget {
  const _PlayerBackdrop({required this.song, required this.background});

  final Song song;
  final PlayerBackground background;

  @override
  Widget build(BuildContext context) {
    switch (background) {
      case PlayerBackground.theme:
        return ColoredBox(color: Theme.of(context).colorScheme.surface);
      case PlayerBackground.black:
        return const ColoredBox(color: Colors.black);
      case _:
    }
    return FutureBuilder<Uint8List?>(
      future: MusicLibrary().loadThumbnail(song, 256),
      builder: (context, art) {
        final bytes = art.data;
        if (bytes == null) return const ColoredBox(color: Colors.black);
        if (background == PlayerBackground.blurredArt) {
          return Stack(
            fit: StackFit.expand,
            children: [
              ImageFiltered(
                imageFilter: ui.ImageFilter.blur(sigmaX: 40, sigmaY: 40),
                child: Image.memory(
                  bytes,
                  fit: BoxFit.cover,
                  gaplessPlayback: true,
                ),
              ),
              // Darkened, so white text stays readable on light covers.
              const ColoredBox(color: Color(0x99000000)),
            ],
          );
        }
        return FutureBuilder<Color?>(
          future: albumColor(song.id, bytes),
          builder: (context, picked) {
            // Kept dark, so white text stays readable on light covers.
            final hsl = HSLColor.fromColor(picked.data ?? Colors.black);
            final tint = hsl
                .withLightness(math.min(hsl.lightness, 0.3))
                .toColor();
            return AnimatedContainer(
              duration: const Duration(milliseconds: 400),
              decoration: BoxDecoration(
                gradient: background == PlayerBackground.gradient
                    ? LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [tint, Colors.black],
                        stops: const [0, 0.75],
                      )
                    : null,
                color: background == PlayerBackground.gradient ? null : tint,
              ),
            );
          },
        );
      },
    );
  }
}

/// Spins its round [child] like a record while the song plays.
class _SpinningRecord extends StatefulWidget {
  const _SpinningRecord({required this.controller, required this.child});

  final PlayerController controller;
  final Widget child;

  @override
  State<_SpinningRecord> createState() => _SpinningRecordState();
}

class _SpinningRecordState extends State<_SpinningRecord>
    with SingleTickerProviderStateMixin {
  late final _spin = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 20),
  );
  StreamSubscription<bool>? _playing;

  @override
  void initState() {
    super.initState();
    _playing = widget.controller.player.playingStream.listen(
      (playing) => playing ? _spin.repeat() : _spin.stop(),
    );
  }

  @override
  void dispose() {
    _playing?.cancel();
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        color: Color(0xFF111111),
        boxShadow: [BoxShadow(color: Colors.black54, blurRadius: 24)],
      ),
      child: RotationTransition(
        turns: _spin,
        child: Stack(
          alignment: Alignment.center,
          children: [
            widget.child,
            // The record's spindle hole.
            Container(
              width: 18,
              height: 18,
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                color: Color(0xFF111111),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Shuffle, previous, play, next and repeat, drawn in the chosen [style].
class _PlayerControls extends StatelessWidget {
  const _PlayerControls({
    required this.controller,
    required this.style,
    required this.wide,
  });

  final PlayerController controller;
  final ControlStyle style;
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final playing = controller.player.playing;
    final playIcon = Icon(
      playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
    );
    final shuffle = IconButton(
      tooltip: controller.smartShuffle.enabled ? 'Smart shuffle' : 'Shuffle',
      color: _fg(context, controller.shuffleEnabled ? 1 : 0.54),
      onPressed: controller.toggleShuffle,
      icon: const Icon(Icons.shuffle_rounded),
    );
    final repeat = IconButton(
      tooltip: 'Repeat',
      color: _fg(
        context,
        controller.player.loopMode != LoopMode.off ? 1 : 0.54,
      ),
      onPressed: controller.cycleLoopMode,
      icon: Icon(
        controller.player.loopMode == LoopMode.one
            ? Icons.repeat_one_rounded
            : Icons.repeat_rounded,
      ),
    );
    const previousIcon = Icon(Icons.skip_previous_rounded);
    const nextIcon = Icon(Icons.skip_next_rounded);
    final playTip = playing ? 'Pause' : 'Play';

    if (style == ControlStyle.pills) {
      final height = wide ? 48.0 : 64.0;
      Widget pill(Widget button, {int flex = 1}) => Expanded(
        flex: flex,
        child: SizedBox(height: height, child: button),
      );
      return Row(
        children: [
          shuffle,
          pill(
            FilledButton.tonal(
              onPressed: controller.previous,
              child: previousIcon,
            ),
          ),
          const SizedBox(width: 8),
          pill(
            flex: 2,
            Tooltip(
              message: playTip,
              child: FilledButton(
                onPressed: controller.togglePlay,
                child: IconTheme.merge(
                  data: const IconThemeData(size: 36),
                  child: playIcon,
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          pill(FilledButton.tonal(onPressed: controller.next, child: nextIcon)),
          repeat,
        ],
      );
    }

    final (Widget previous, Widget play, Widget next) = switch (style) {
      ControlStyle.circles => (
        IconButton.outlined(
          tooltip: 'Previous',
          onPressed: controller.previous,
          iconSize: 30,
          icon: previousIcon,
        ),
        IconButton.filled(
          tooltip: playTip,
          onPressed: controller.togglePlay,
          padding: EdgeInsets.all(wide ? 10 : 20),
          iconSize: 40,
          icon: playIcon,
        ),
        IconButton.outlined(
          tooltip: 'Next',
          onPressed: controller.next,
          iconSize: 30,
          icon: nextIcon,
        ),
      ),
      ControlStyle.bigMinimal => (
        IconButton(
          tooltip: 'Previous',
          onPressed: controller.previous,
          iconSize: 48,
          icon: previousIcon,
        ),
        IconButton(
          tooltip: playTip,
          onPressed: controller.togglePlay,
          iconSize: wide ? 56 : 76,
          icon: playIcon,
        ),
        IconButton(
          tooltip: 'Next',
          onPressed: controller.next,
          iconSize: 48,
          icon: nextIcon,
        ),
      ),
      _ => (
        IconButton(
          tooltip: 'Previous',
          onPressed: controller.previous,
          iconSize: 34,
          icon: previousIcon,
        ),
        IconButton.filled(
          tooltip: playTip,
          onPressed: controller.togglePlay,
          padding: EdgeInsets.all(wide ? 10 : 18),
          iconSize: 38,
          icon: playIcon,
        ),
        IconButton(
          tooltip: 'Next',
          onPressed: controller.next,
          iconSize: 34,
          icon: nextIcon,
        ),
      ),
    };
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [shuffle, previous, play, next, repeat],
    );
  }
}

/// The phone's media volume, not the player's, which levelling and the sleep
/// timer's fade already use.
class _VolumeSlider extends StatefulWidget {
  const _VolumeSlider();

  @override
  State<_VolumeSlider> createState() => _VolumeSliderState();
}

class _VolumeSliderState extends State<_VolumeSlider> {
  // shortcut: read once when shown, so the hardware buttons' changes appear
  // only next time; listen to volume changes if that matters.
  double? _volume;

  @override
  void initState() {
    super.initState();
    MusicLibrary.mediaVolume().then((value) {
      if (mounted) setState(() => _volume = value);
    });
  }

  @override
  Widget build(BuildContext context) {
    final volume = _volume;
    if (volume == null) return const SizedBox(height: 48);
    return Row(
      children: [
        Icon(Icons.volume_down_rounded, color: _fg(context, 0.54)),
        Expanded(
          child: Slider(
            value: volume,
            onChanged: (value) {
              setState(() => _volume = value);
              MusicLibrary.setMediaVolume(value);
            },
          ),
        ),
        Icon(Icons.volume_up_rounded, color: _fg(context, 0.54)),
      ],
    );
  }
}

/// The file's format and audio details, and any volume levelling applied.
class _QualityLabel extends StatelessWidget {
  const _QualityLabel({
    required this.controller,
    required this.song,
    this.alignment = Alignment.centerLeft,
  });

  final AlignmentGeometry alignment;

  final PlayerController controller;
  final Song song;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Map<String, Object?>>(
      future: MusicLibrary().loadAudioInfo(song),
      builder: (context, snapshot) {
        final info = snapshot.connectionState == ConnectionState.done
            ? snapshot.data ?? const <String, Object?>{}
            : const <String, Object?>{};
        final gain = controller.levelGain;
        return Align(
          alignment: alignment,
          child: Text(
            [
              qualityLabel(song.format, info),
              if (gain != null)
                '${gain > 0 ? '+' : ''}${gain.toStringAsFixed(1)} dB',
            ].join(' · '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: _fg(context, 0.54), fontSize: 11),
          ),
        );
      },
    );
  }
}

/// The player's text and icon color, at [alpha]; follows the player theme.
Color _fg(BuildContext context, [double alpha = 1]) =>
    Theme.of(context).colorScheme.onSurface.withValues(alpha: alpha);

class _DeviceArtwork extends StatelessWidget {
  const _DeviceArtwork({
    required this.song,
    required this.size,
    this.shape = ArtShape.square,
  });

  final Song song;
  final double size;
  final ArtShape shape;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final pixels = (size * MediaQuery.devicePixelRatioOf(context)).round();
    return ValueListenableBuilder(
      valueListenable: MusicLibrary.artworkChanged,
      builder: (context, _, _) => FutureBuilder<Uint8List?>(
        // Sized thumbnail: MediaStore caches it, unlike the full embedded image.
        future: MusicLibrary().loadThumbnail(song, pixels),
        builder: (context, snapshot) {
          final bytes = snapshot.data;
          return _shaped(
            shape,
            size,
            colors,
            bytes == null
                ? Icon(
                    Icons.album_outlined,
                    color: colors.onSurfaceVariant,
                    size: size * 0.24,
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
    );
  }
}

class _WaveformSeekBar extends StatelessWidget {
  const _WaveformSeekBar({
    required this.controller,
    required this.song,
    this.height = 72,
  });

  final PlayerController controller;
  final Song song;
  final double height;

  String _label(Duration duration) {
    final minutes = duration.inMinutes;
    final seconds = duration.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: lookOptions,
      builder: (context, look, _) => FutureBuilder<List<double>?>(
        future: MusicLibrary.waveform(song, 72),
        builder: (context, bars) => StreamBuilder<Duration>(
          stream: controller.player.positionStream,
          builder: (context, snapshot) {
            final duration = controller.player.duration ?? song.duration;
            final position = snapshot.data ?? Duration.zero;
            final max = math.max(1, duration.inMilliseconds).toDouble();
            final value = position.inMilliseconds
                .clamp(0, max.toInt())
                .toDouble();
            final progress = value / max;
            return Column(
              children: [
                SizedBox(
                  height: height,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Positioned.fill(
                        child: CustomPaint(
                          painter: _WaveformPainter(
                            style: look.seekBar,
                            color: Theme.of(context).colorScheme.onSurface,
                            phase: position.inMilliseconds / 1000 * 2 * math.pi,
                            // Shaped stand-in until the real bars are decoded.
                            // FutureBuilder still holds the previous song's meanwhile.
                            peaks:
                                (bars.connectionState == ConnectionState.done
                                    ? bars.data
                                    : null) ??
                                waveformPeaks(song.id, 72),
                            progress: progress,
                          ),
                        ),
                      ),
                      Positioned.fill(
                        child: SliderTheme(
                          data: SliderTheme.of(context).copyWith(
                            activeTrackColor: Colors.transparent,
                            inactiveTrackColor: Colors.transparent,
                            trackHeight: 0,
                            thumbColor: Theme.of(context).colorScheme.onSurface,
                            thumbShape: const RoundSliderThumbShape(
                              enabledThumbRadius: 4,
                            ),
                            overlayColor: Theme.of(context)
                                .colorScheme
                                .onSurface
                                .withValues(alpha: 0.12),
                          ),
                          child: Slider(
                            // No inset, so the dot spans the same width as the waveform bars.
                            padding: EdgeInsets.zero,
                            value: value,
                            max: max,
                            onChanged: (next) => controller.player.seek(
                              Duration(milliseconds: next.round()),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      _label(position),
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                    Text(
                      _label(duration),
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _WaveformPainter extends CustomPainter {
  const _WaveformPainter({
    required this.style,
    required this.peaks,
    required this.progress,
    this.color = Colors.white,
    this.phase = 0,
  });

  final SeekBarStyle style;
  final List<double> peaks;
  final double progress;
  final Color color;

  /// Shifts the squiggle; follows the play position, so it moves only while playing.
  final double phase;

  @override
  void paint(Canvas canvas, Size size) {
    final spacing = size.width / peaks.length;
    final mid = size.height / 2;
    final played = size.width * progress;
    final rest = color.withValues(alpha: 0.24);
    // Draws the shape twice, clipped at the playhead: played part, then the rest.
    void split(void Function(Paint paint) draw) {
      for (final (from, to, paintColor) in [
        (0.0, played, color),
        (played, size.width, rest),
      ]) {
        canvas.save();
        canvas.clipRect(Rect.fromLTRB(from, 0, to, size.height));
        draw(Paint()..color = paintColor);
        canvas.restore();
      }
    }

    void bars({required bool fromBottom}) => split((paint) {
      paint
        ..strokeWidth = math.max(1, spacing * 0.42)
        ..strokeCap = StrokeCap.round;
      for (var index = 0; index < peaks.length; index++) {
        final x = spacing * (index + 0.5);
        final height = peaks[index] * size.height;
        canvas.drawLine(
          Offset(x, fromBottom ? size.height : mid - height / 2),
          Offset(x, fromBottom ? size.height - height : mid + height / 2),
          paint,
        );
      }
    });

    switch (style) {
      case SeekBarStyle.bars:
        bars(fromBottom: false);
      case SeekBarStyle.mirrorBars:
        bars(fromBottom: true);
      case SeekBarStyle.wave:
        // Curves through the midpoints between bar tops, mirrored below.
        final top = [
          Offset(0, mid),
          for (var index = 0; index < peaks.length; index++)
            Offset(spacing * (index + 0.5), mid - peaks[index] * mid),
          Offset(size.width, mid),
        ];
        final bottom = [
          for (final point in top.reversed)
            Offset(point.dx, 2 * mid - point.dy),
        ];
        final path = Path()..moveTo(0, mid);
        for (final points in [top, bottom]) {
          for (var index = 1; index < points.length; index++) {
            final a = points[index - 1];
            final b = points[index];
            path.quadraticBezierTo(
              a.dx,
              a.dy,
              (a.dx + b.dx) / 2,
              (a.dy + b.dy) / 2,
            );
          }
          path.lineTo(points.last.dx, points.last.dy);
        }
        path.close();
        split((paint) => canvas.drawPath(path, paint));
      case SeekBarStyle.dots:
        split((paint) {
          for (var index = 0; index < peaks.length; index++) {
            final radius = spacing * (0.12 + 0.33 * peaks[index]);
            canvas.drawCircle(
              Offset(spacing * (index + 0.5), mid),
              radius,
              paint,
            );
          }
        });
      case SeekBarStyle.line:
        split((paint) {
          paint
            ..strokeWidth = 3
            ..strokeCap = StrokeCap.round;
          canvas.drawLine(
            Offset(1.5, mid),
            Offset(size.width - 1.5, mid),
            paint,
          );
        });
      case SeekBarStyle.squiggle:
        final stroke = Paint()
          ..strokeWidth = 4
          ..strokeCap = StrokeCap.round
          ..style = PaintingStyle.stroke;
        final amplitude = math.min(mid * 0.5, 5.0);
        final wave = Path()..moveTo(2, mid + amplitude * math.sin(phase));
        for (var x = 2.0; x <= played; x += 2) {
          wave.lineTo(
            x,
            mid + amplitude * math.sin(x / 30 * 2 * math.pi + phase),
          );
        }
        canvas.drawPath(wave, stroke..color = color);
        if (played < size.width - 2) {
          canvas.drawLine(
            Offset(math.max(played + 6, 2), mid),
            Offset(size.width - 2, mid),
            stroke..color = rest,
          );
        }
      case SeekBarStyle.pill:
        final thickness = math.min(14.0, size.height * 0.4);
        split(
          (paint) => canvas.drawRRect(
            RRect.fromRectAndRadius(
              Rect.fromCenter(
                center: Offset(size.width / 2, mid),
                width: size.width,
                height: thickness,
              ),
              Radius.circular(thickness / 2),
            ),
            paint,
          ),
        );
      case SeekBarStyle.segments:
        const count = 32;
        final step = size.width / count;
        final height = math.min(12.0, size.height * 0.35);
        for (var index = 0; index < count; index++) {
          final rect = Rect.fromLTWH(
            step * index + step * 0.15,
            mid - height / 2,
            step * 0.7,
            height,
          );
          canvas.drawRRect(
            RRect.fromRectAndRadius(rect, const Radius.circular(2)),
            Paint()..color = rect.center.dx <= played ? color : rest,
          );
        }
    }
  }

  @override
  bool shouldRepaint(_WaveformPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.peaks != peaks ||
      oldDelegate.style != style ||
      oldDelegate.color != color ||
      oldDelegate.phase != phase;
}
