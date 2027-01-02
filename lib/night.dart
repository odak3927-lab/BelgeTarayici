import 'package:flutter/widgets.dart';

/// Whether the night view is on: the app and the pages of documents are dark.
class Night extends InheritedNotifier<ValueNotifier<bool>> {
  const Night({super.key, required super.notifier, required super.child});

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<Night>()?.notifier?.value ??
      false;

  static void toggle(BuildContext context) {
    final night = context.getInheritedWidgetOfExactType<Night>()?.notifier;
    if (night != null) night.value = !night.value;
  }
}
