// Added by Neulinc
import 'package:flutter/material.dart';

/// Which files of which session continue where an earlier attempt stopped, as `sessionId/fileId`: until their first new
/// byte they are being checked, not stalled.
final resumedParts = <String>{};

/// The free space below a list of files: [child] if there is room for [height], nothing if the window is too short or
/// the list too long. Never makes the list scroll.
class SliverFreeSpace extends StatelessWidget {
  final double height;

  /// Covered at the bottom by something else.
  final double reserved;
  final Widget child;

  const SliverFreeSpace({required this.height, required this.reserved, required this.child, super.key});

  @override
  Widget build(BuildContext context) {
    return SliverLayoutBuilder(
      builder: (context, constraints) {
        final free = constraints.viewportMainAxisExtent - constraints.precedingScrollExtent - reserved;
        return SliverToBoxAdapter(
          child: free < height
              ? null
              : SizedBox(
                  height: free,
                  child: Center(child: child),
                ),
        );
      },
    );
  }
}
