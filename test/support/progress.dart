import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noted/widgets/pen_line.dart';

/// The pen line of a set of tasks that is [percent] done.
Finder tasksDone(int percent) => find.byWidgetPredicate((Widget widget) =>
    widget is PenLine &&
    widget.semanticsLabel == 'Tasks done' &&
    (widget.value * 100).round() == percent);
