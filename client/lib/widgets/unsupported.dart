import 'package:material_ui/material_ui.dart';

import '../l10n/app_strings.dart';

/// Single response for every entry that exists only to show the layout.
void showUnsupported(BuildContext context) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(AppStrings.of(context).unsupported, textAlign: TextAlign.center),
        width: 240,
        duration: const Duration(milliseconds: 1400),
      ),
    );
}
