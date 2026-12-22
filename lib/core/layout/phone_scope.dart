import 'package:flutter/widgets.dart';

/// Below this width the app uses the phone layout: an app bar, full-width
/// screens and a bottom bar instead of the title bar and sidebar.
const kPhoneBreakpoint = 720.0;

/// Tells screens they are shown in the phone shell, so they can drop their
/// own large title (the app bar has it) and stack their panes.
class PhoneScope extends InheritedWidget {
  const PhoneScope({super.key, required this.phone, required super.child});

  final bool phone;

  /// Outside the shell (a dialog or sheet on the root navigator), by the
  /// window's width.
  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PhoneScope>()?.phone ??
      (MediaQuery.maybeSizeOf(context)?.width ?? kPhoneBreakpoint) < kPhoneBreakpoint;

  @override
  bool updateShouldNotify(PhoneScope oldWidget) => oldWidget.phone != phone;
}

/// Whether [context] is in the phone layout.
bool isPhone(BuildContext context) => PhoneScope.of(context);
