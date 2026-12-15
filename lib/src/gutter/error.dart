import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher_string.dart';

import '../analyzer/models/issue.dart';
import '../line_numbers/gutter_style.dart';
import 'clickable.dart';

/// The icon the gutter renders for an issue when nothing overrides it.
///
/// Built from [defaultIssueIcon] so the two can never disagree: if the default
/// glyph ever changes, the constant changes with it and a style that sets
/// nothing still matches.
const errorIcon = Icon(defaultIssueIcon, color: Colors.red, size: 16);

class GutterErrorWidget extends StatefulWidget {
  final Issue issue;
  final TextStyle popupTextStyle;

  /// The glyph shown for the issue.
  ///
  /// Defaults to [errorIcon] — the icon the gutter has always rendered. The
  /// gutter passes the glyph [GutterStyle.issueIcon] resolved for the issue's
  /// own type; a host mounting this widget directly can pass its own.
  final Widget icon;

  /// Decoration of the popup's container.
  ///
  /// Null derives it from [popupTextStyle]'s `backgroundColor` and `color`,
  /// which is what the popup has always used. The gutter passes
  /// [GutterStyle.errorPopupDecoration]; a host mounting this widget directly
  /// can pass its own.
  final BoxDecoration? popupDecoration;

  const GutterErrorWidget(
    this.issue,
    this.popupTextStyle, {
    super.key,
    this.icon = errorIcon,
    this.popupDecoration,
  });

  @override
  State<GutterErrorWidget> createState() => _GutterErrorWidgetState();
}

class _GutterErrorWidgetState extends State<GutterErrorWidget> {
  OverlayEntry? _entry;
  bool _mouseEnteredPopup = false;

  @override
  void dispose() {
    _entry?.remove();
    _entry = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (event) {
        setState(() {
          _mouseEnteredPopup = false;
          if (_entry != null) {
            return;
          }
          _entry = _getErrorPopup();
          final overlay = Overlay.of(context);
          overlay.insert(_entry!);
        });
      },
      onExit: (event) {
        // Delay event here to keep overlay
        // if mouse has exited the icon and entered popup.
        Future.delayed(const Duration(milliseconds: 50), () {
          if (!mounted) {
            return;
          }
          setState(() {
            if (!_mouseEnteredPopup) {
              _entry?.remove();
              _entry = null;
            }
          });
        });
      },
      child: widget.icon,
    );
  }

  OverlayEntry _getErrorPopup() {
    final style = widget.popupTextStyle;
    final issue = widget.issue;

    final renderBox = context.findRenderObject() as RenderBox?;
    if (renderBox == null) {
      return OverlayEntry(builder: (context) => Container());
    }
    final width = renderBox.size.width;
    final offset = renderBox.localToGlobal(Offset.zero);

    return OverlayEntry(
      builder: (context) {
        return Positioned(
          left: offset.dx + width,
          top: offset.dy,
          child: MouseRegion(
            onEnter: (event) => setState(() {
              _mouseEnteredPopup = true;
            }),
            onExit: (event) => setState(() {
              _mouseEnteredPopup = false;
              _entry?.remove();
              _entry = null;
            }),
            child: DefaultTextStyle(
              style: style,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.all(12),
                    constraints: const BoxConstraints(
                      minWidth: 100,
                      maxWidth: 500,
                    ),
                    decoration:
                        widget.popupDecoration ??
                        BoxDecoration(
                          color: style.backgroundColor,
                          border: style.color != null
                              ? Border.all(color: style.color!)
                              : null,
                        ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(issue.message),
                        if (issue.url != null) ...[
                          ClickableWidget(
                            child: Text(issue.url!),
                            onTap: () {
                              unawaited(launchUrlString(issue.url!));
                            },
                          ),
                        ],
                        if (issue.suggestion != null) ...[
                          Divider(color: style.color),
                          Text(issue.suggestion!),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
