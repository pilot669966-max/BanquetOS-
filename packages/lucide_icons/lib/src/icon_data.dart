// @dart=3.3
import 'package:flutter/widgets.dart';

// Патч совместимости с Flutter 3.50+: IconData стал final,
// наследование запрещено. LucideIconData оставлен как псевдоним;
// все константы в lucide_icons.dart создаются напрямую как IconData.
typedef LucideIconData = IconData;