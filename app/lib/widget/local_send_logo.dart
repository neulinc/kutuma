// Modified by Neulinc
import 'package:flutter/material.dart';
import 'package:localsend_app/gen/assets.gen.dart';
import 'package:localsend_app/neusend/widgets/neusend_wordmark.dart';

class LocalSendLogo extends StatelessWidget {
  final bool withText;

  const LocalSendLogo({required this.withText});

  @override
  Widget build(BuildContext context) {
    if (withText) {
      return const Center(child: NeuSendWordmark(width: 260));
    }
    return Assets.img.logo512.image(width: 200, height: 200);
  }
}
