import 'package:kohera/features/home/screens/home_shell.dart';
import 'package:material_ui/material_ui.dart';

/// Presents [builder] on the surface matching the current layout: a modal
/// bottom sheet on narrow screens, a Material 3 modal side sheet
/// (trailing edge, full height, scrim) on wide screens.
///
/// The decision is made once at presentation time from
/// [HomeShell.wideBreakpoint]; an open surface does not morph when the
/// window crosses the breakpoint.
Future<T?> showAdaptiveSurface<T>({
  required BuildContext context,
  required WidgetBuilder builder,
}) {
  final isNarrow =
      MediaQuery.sizeOf(context).width < HomeShell.wideBreakpoint;
  if (isNarrow) {
    return showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(ctx).bottom,
        ),
        child: builder(ctx),
      ),
    );
  }
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.black54,
    transitionDuration: const Duration(milliseconds: 250),
    pageBuilder: (ctx, animation, secondaryAnimation) => Align(
      alignment: AlignmentDirectional.centerEnd,
      child: SizedBox(
        width: 400,
        height: double.infinity,
        child: Material(
          color: Theme.of(ctx).colorScheme.surface,
          child: Column(
            children: [
              Align(
                alignment: AlignmentDirectional.topEnd,
                child: IconButton(
                  icon: const Icon(Icons.close),
                  tooltip:
                      MaterialLocalizations.of(ctx).closeButtonTooltip,
                  onPressed: () => Navigator.of(ctx).pop(),
                ),
              ),
              Expanded(child: builder(ctx)),
            ],
          ),
        ),
      ),
    ),
    transitionBuilder: (ctx, animation, secondaryAnimation, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
      );
      return SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(1, 0),
          end: Offset.zero,
        ).animate(curved),
        child: child,
      );
    },
  );
}
