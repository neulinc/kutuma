// Modified by Neulinc
import 'dart:math';

import 'package:localsend_app/kutuma/alias_words.dart';

String generateRandomAlias() {
  final random = Random();
  return '${aliasAdjectives[random.nextInt(aliasAdjectives.length)]} ${aliasAnimals[random.nextInt(aliasAnimals.length)]}';
}
