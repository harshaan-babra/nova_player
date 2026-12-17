part of 'music_home_page.dart';

Future<void> showQueueSheet(BuildContext context, PlayerController controller) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) => DefaultTabController(
      length: 2,
      child: _QueueSheet(controller: controller),
    ),
  );
}

class _QueueSheet extends StatelessWidget {
  const _QueueSheet({required this.controller});

  final PlayerController controller;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final queue = controller.upcomingQueue;
        final upNext = controller.upNext;
        return SafeArea(
          child: SizedBox(
            height: MediaQuery.sizeOf(context).height * 0.7,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 4, 24, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Queue',
                        style: Theme.of(context).textTheme.headlineSmall
                            ?.copyWith(fontWeight: FontWeight.w900),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        controller.queueMode.description,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                _QueueChips(controller: controller),
                const TabBar(
                  tabs: [
                    Tab(text: 'Queue'),
                    Tab(text: 'Recently played'),
                  ],
                ),
                Expanded(
                  child: TabBarView(
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const SizedBox(height: 8),
                          if (controller.currentSong case final song?)
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                              ),
                              child: ListTile(
                                leading: NovaArtwork(song: song, size: 48),
                                title: Text(
                                  controller.player.loopMode == LoopMode.one
                                      ? 'PLAYING NOW · ON REPEAT'
                                      : 'PLAYING NOW',
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w900,
                                    letterSpacing: 1.5,
                                  ),
                                ),
                                subtitle: Text(
                                  song.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                          const Divider(height: 24),
                          Expanded(
                            child: upNext.isEmpty
                                ? const Center(
                                    child: Padding(
                                      padding: EdgeInsets.all(32),
                                      child: Text(
                                        'Nothing plays after this song. Swipe a song left or use its menu to queue it.',
                                        textAlign: TextAlign.center,
                                      ),
                                    ),
                                  )
                                : CustomScrollView(
                                    slivers: [
                                      if (queue.isNotEmpty) ...[
                                        _queueHeading(
                                          context,
                                          'QUEUED · ${queue.length}',
                                        ),
                                        // Long-press a queued song to drag it to a new position.
                                        SliverPadding(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 12,
                                          ),
                                          sliver: SliverReorderableList(
                                            itemCount: queue.length,
                                            onReorderItem:
                                                controller.moveUpcoming,
                                            itemBuilder: (context, index) =>
                                                ReorderableDelayedDragStartListener(
                                                  // Index key: the same song may be queued twice.
                                                  key: ValueKey(index),
                                                  index: index,
                                                  child: Material(
                                                    type: MaterialType
                                                        .transparency,
                                                    child: _upNextTile(
                                                      context,
                                                      upNext,
                                                      index,
                                                      trailing: IconButton(
                                                        tooltip:
                                                            'Remove from queue',
                                                        onPressed: () =>
                                                            controller
                                                                .removeUpcomingAt(
                                                                  index,
                                                                ),
                                                        icon: const Icon(
                                                          Icons.close_rounded,
                                                        ),
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                          ),
                                        ),
                                      ],
                                      if (upNext.length > queue.length) ...[
                                        _queueHeading(
                                          context,
                                          queue.isEmpty ? 'UP NEXT' : 'THEN',
                                        ),
                                        SliverPadding(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 12,
                                          ),
                                          sliver: SliverList.builder(
                                            itemCount:
                                                upNext.length - queue.length,
                                            itemBuilder: (context, index) =>
                                                _upNextTile(
                                                  context,
                                                  upNext,
                                                  queue.length + index,
                                                ),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                          ),
                        ],
                      ),
                      _RecentlyPlayed(controller: controller),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _queueHeading(BuildContext context, String text) => SliverToBoxAdapter(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 8),
      child: Text(
        text,
        style: Theme.of(context).textTheme.labelMedium
            ?.copyWith(fontWeight: FontWeight.w900, letterSpacing: 1.2),
      ),
    ),
  );

  /// A song in [upNext]; the first one is marked as playing next, unless
  /// Repeat One plays the current song again.
  Widget _upNextTile(
    BuildContext context,
    List<Song> upNext,
    int index, {
    Widget? trailing,
  }) {
    final song = upNext[index];
    final colors = Theme.of(context).colorScheme;
    final isNext = index == 0 && controller.player.loopMode != LoopMode.one;
    return ListTile(
      leading: NovaArtwork(song: song, size: 46),
      title: Text(song.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        isNext ? 'Next · ${song.artist}' : '${song.artist} · ${song.format}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: isNext
            ? TextStyle(color: colors.primary, fontWeight: FontWeight.w700)
            : null,
      ),
      trailing: trailing,
      onTap: () => controller.playUpNext(index),
    );
  }
}

/// The queues as chips: tap to switch, long-press to rename or delete.
class _QueueChips extends StatelessWidget {
  const _QueueChips({required this.controller});

  final PlayerController controller;

  Future<void> _manage(BuildContext context, int index) async {
    final queues = QueueSet.instance;
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.edit_rounded),
              title: Text('Rename ${queues.queues[index].name}'),
              onTap: () => Navigator.pop(sheet, 'rename'),
            ),
            if (queues.queues.length > 1)
              ListTile(
                leading: const Icon(Icons.delete_outline_rounded),
                title: Text('Delete ${queues.queues[index].name}'),
                subtitle: const Text('Its songs stay in your library'),
                onTap: () => Navigator.pop(sheet, 'delete'),
              ),
          ],
        ),
      ),
    );
    if (!context.mounted) return;
    if (action == 'delete') return queues.delete(index, controller);
    if (action == 'rename') {
      final name = TextEditingController(text: queues.queues[index].name);
      final value = await showDialog<String>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: const Text('Rename queue'),
          content: TextField(
            controller: name,
            autofocus: true,
            onSubmitted: (text) => Navigator.pop(dialog, text),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, name.text),
              child: const Text('Rename'),
            ),
          ],
        ),
      );
      name.dispose();
      if (value != null) await queues.rename(index, value);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: QueueSet.instance,
    builder: (context, _) {
      final queues = QueueSet.instance;
      // One queue needs no switcher.
      if (queues.queues.length < 2) return const SizedBox.shrink();
      return SizedBox(
        height: 48,
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 20),
          children: [
            for (final (i, queue) in queues.queues.indexed)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: GestureDetector(
                  onLongPress: () => _manage(context, i),
                  child: ChoiceChip(
                    label: Text('${queue.name} · ${queue.ids.length}'),
                    selected: i == queues.active,
                    onSelected: (_) async {
                      final ok = await queues.switchTo(i, controller);
                      if (!ok && context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              'None of the songs in ${queue.name} are on '
                              'this phone any more.',
                            ),
                          ),
                        );
                      }
                    },
                  ),
                ),
              ),
          ],
        ),
      );
    },
  );
}
