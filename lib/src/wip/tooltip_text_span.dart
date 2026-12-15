import 'package:material_ui/material_ui.dart';

const double lineNumberWidth = 42;
const TextAlign lineNumberAlign = TextAlign.right;
const double lineNumberMargin = 5;

class TooltipTextSpan extends WidgetSpan {
  TooltipTextSpan({
    required String message,
    required String number,
    required TextStyle? style,
  }) : super(
         child: Tooltip(
           message: message,
           child: Container(
             padding: EdgeInsets.only(right: lineNumberMargin),
             decoration: BoxDecoration(
               color: Colors.red,
               borderRadius: BorderRadius.all(Radius.circular(4)),
             ),
             width: lineNumberWidth,
             child: Text(number, textAlign: lineNumberAlign, style: style),
           ),
         ),
       );
}
