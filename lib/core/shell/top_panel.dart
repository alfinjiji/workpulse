import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';

/// A small panel that drops from the title bar over any screen. Esc or a
/// click outside closes it.
Future<T?> showTopPanel<T>(BuildContext context, {required Key key, required Widget child}) => showDialog<T>(
  context: context,
  barrierColor: Colors.transparent,
  builder: (_) => Align(
    alignment: Alignment.topRight,
    child: Padding(
      padding: const EdgeInsets.only(top: 46, right: 12, bottom: 12),
      child: Material(
        key: key,
        color: AppColors.surface,
        elevation: 12,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.xl),
          side: const BorderSide(color: AppColors.borderStrong),
        ),
        child: SizedBox(
          width: 360,
          child: Padding(padding: const EdgeInsets.all(16), child: child),
        ),
      ),
    ),
  ),
);
