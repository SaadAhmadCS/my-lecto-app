import 'dart:io';

import 'package:flutter/material.dart';

import '../../../../core/services/ai_share_service.dart';

/// The photos taken during a lecture, one to a screen, with a pinch to zoom.
///
/// Photos of the board could be taken while recording and then never seen
/// again: nothing in the app opened them.
class LecturePhotosScreen extends StatefulWidget {
  const LecturePhotosScreen({super.key, required this.photos});

  final List<({String path, Duration at})> photos;

  static Future<void> open(
    BuildContext context,
    List<({String path, Duration at})> photos,
  ) => Navigator.of(context, rootNavigator: true).push<void>(
    MaterialPageRoute(
      builder: (_) => LecturePhotosScreen(photos: photos),
      settings: const RouteSettings(name: '/recording/photos'),
      fullscreenDialog: true,
    ),
  );

  @override
  State<LecturePhotosScreen> createState() => _LecturePhotosScreenState();
}

class _LecturePhotosScreenState extends State<LecturePhotosScreen> {
  final _pages = PageController();
  int _at = 0;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final photo = widget.photos[_at];

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        title: Text(
          '${_at + 1} of ${widget.photos.length}'
          ' · ${AiShareService.formatClock(photo.at)} into the lecture',
          style: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w700,
            color: Colors.white,
          ),
        ),
      ),
      body: PageView.builder(
        controller: _pages,
        itemCount: widget.photos.length,
        onPageChanged: (i) => setState(() => _at = i),
        itemBuilder: (context, i) => InteractiveViewer(
          maxScale: 6,
          child: Center(
            child: Image.file(
              File(widget.photos[i].path),
              // Enough to read a formula zoomed in, and a tenth of what the
              // camera wrote.
              cacheWidth: 2400,
              errorBuilder: (_, _, _) => const Padding(
                padding: EdgeInsets.all(40),
                child: Text(
                  'This photo is not on the phone any more.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white70, height: 1.5),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
