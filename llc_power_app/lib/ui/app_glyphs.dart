import 'package:prism_ui/icons/icons.dart';

/// Custom stroke-based `Glyph` icon set designed on prism_ui's 24×24 grid
/// to match FlClash's crisp rounded iconography.
abstract final class AppGlyphs {
  // Navigation
  static const dashboard = Glyph([
    GlyphBox(3.5, 3.5, 10.5, 10.5, 2.5),
    GlyphBox(13.5, 3.5, 20.5, 8.5, 2.5),
    GlyphBox(3.5, 13.5, 10.5, 20.5, 2.5),
    GlyphBox(13.5, 11.5, 20.5, 20.5, 2.5),
  ]);

  static const calibrate = Glyph([
    GlyphPath(
      'M14.7 6.3a1 1 0 0 0 0 1.4l1.6 1.6a1 1 0 0 0 1.4 0l3.77-3.77'
      'a6 6 0 0 1-7.94 7.94l-6.91 6.91a2.12 2.12 0 0 1-3-3l6.91-6.91'
      'a6 6 0 0 1 7.94-7.94l-3.76 3.76Z',
    ),
  ]);

  static const terminal = Glyph([
    GlyphBox(3, 4.5, 21, 19.5, 3),
    GlyphPolyline([
      GlyphVertex(7.5, 9.5),
      GlyphVertex(10.5, 12, 0.4),
      GlyphVertex(7.5, 14.5),
    ], role: GlyphRole.detail),
    GlyphPolyline([
      GlyphVertex(12.5, 14.5),
      GlyphVertex(16.5, 14.5),
    ], role: GlyphRole.detail),
  ]);

  static const settings = Glyph([
    GlyphPath(
      'M12.22 2h-.44a2 2 0 0 0-2 2v.18a2 2 0 0 1-1 1.73l-.43.25a2 2 0 0 1-2 0'
      'l-.15-.08a2 2 0 0 0-2.73.73l-.22.38a2 2 0 0 0 .73 2.73l.15.1'
      'a2 2 0 0 1 1 1.72v.51a2 2 0 0 1-1 1.74l-.15.09a2 2 0 0 0-.73 2.73'
      'l.22.38a2 2 0 0 0 2.73.73l.15-.08a2 2 0 0 1 2 0l.43.25a2 2 0 0 1 1 1.73'
      'V20a2 2 0 0 0 2 2h.44a2 2 0 0 0 2-2v-.18a2 2 0 0 1 1-1.73l.43-.25'
      'a2 2 0 0 1 2 0l.15.08a2 2 0 0 0 2.73-.73l.22-.39a2 2 0 0 0-.73-2.73'
      'l-.15-.08a2 2 0 0 1-1-1.74v-.5a2 2 0 0 1 1-1.74l.15-.09'
      'a2 2 0 0 0 .73-2.73l-.22-.38a2 2 0 0 0-2.73-.73l-.15.08a2 2 0 0 1-2 0'
      'l-.43-.25a2 2 0 0 1-1-1.73V4a2 2 0 0 0-2-2Z',
    ),
    GlyphCircle(12, 12, 3, role: GlyphRole.detail),
  ]);

  // Power & electrical
  static const power = Glyph([
    GlyphPath('M18.36 6.64a9 9 0 1 1-12.73 0', role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(12, 2.5),
      GlyphVertex(12, 11.5),
    ], role: GlyphRole.line),
  ]);

  static const powerOff = Glyph([
    GlyphPath('M18.36 6.64a9 9 0 0 1 .4 12.2', role: GlyphRole.line),
    GlyphPath('M5.64 6.64a9 9 0 0 0 10.6 14.3', role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(12, 2.5),
      GlyphVertex(12, 8.5),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(3.5, 3.5),
      GlyphVertex(20.5, 20.5),
    ], role: GlyphRole.line),
  ]);

  static const bolt = Glyph([
    GlyphPolyline([
      GlyphVertex(13, 2.5),
      GlyphVertex(4.5, 13.5),
      GlyphVertex(11.5, 13.5),
      GlyphVertex(11, 21.5),
      GlyphVertex(19.5, 10.5),
      GlyphVertex(12.5, 10.5),
    ], closed: true),
  ]);

  static const gauge = Glyph([
    GlyphPath('M4.93 18.5a9 9 0 1 1 14.14 0', role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(12, 13.5),
      GlyphVertex(16, 9),
    ], role: GlyphRole.line),
    GlyphCircle(12, 13.5, 1.5, solid: true, role: GlyphRole.line),
  ]);

  static const speed = Glyph([
    GlyphCircle(12, 12, 9),
    GlyphPolyline([
      GlyphVertex(12, 12),
      GlyphVertex(16.2, 8.5),
    ], role: GlyphRole.detail),
    GlyphPolyline([
      GlyphVertex(7.5, 16),
      GlyphVertex(16.5, 16),
    ], role: GlyphRole.detail),
  ]);

  static const chart = Glyph([
    GlyphPolyline([
      GlyphVertex(3.5, 19.5),
      GlyphVertex(20.5, 19.5),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(4.5, 15.5),
      GlyphVertex(9.5, 10.5, 0.5),
      GlyphVertex(13.5, 13.5, 0.5),
      GlyphVertex(19.5, 6.5),
    ], role: GlyphRole.line),
  ]);

  static const activity = Glyph([
    GlyphPolyline([
      GlyphVertex(2.5, 12),
      GlyphVertex(6.5, 12),
      GlyphVertex(9.5, 4.5),
      GlyphVertex(14.5, 19.5),
      GlyphVertex(17.5, 12),
      GlyphVertex(21.5, 12),
    ], role: GlyphRole.line),
  ]);

  static const thermometer = Glyph([
    GlyphPath(
      'M14 14.76V5a2 2 0 1 0-4 0v9.76a4 4 0 1 0 4 0Z',
    ),
    GlyphCircle(12, 17.5, 1.2, solid: true, role: GlyphRole.detail),
  ]);

  static const fan = Glyph([
    GlyphPath(
      'M12 12c-1.5-4.5 1-8.5 4.5-7.5s3 5.5-.5 7.5'
      'M12 12c4.5-1.5 8.5 1 7.5 4.5s-5.5 3-7.5-.5'
      'M12 12c1.5 4.5-1 8.5-4.5 7.5s-3-5.5.5-7.5'
      'M12 12c-4.5 1.5-8.5-1-7.5-4.5s5.5-3 7.5.5',
      role: GlyphRole.line,
    ),
    GlyphCircle(12, 12, 1.5, solid: true, role: GlyphRole.line),
  ]);

  static const chip = Glyph([
    GlyphBox(6.5, 6.5, 17.5, 17.5, 2),
    GlyphBox(10, 10, 14, 14, 0.8, role: GlyphRole.detail),
    GlyphPolyline([GlyphVertex(9.5, 3), GlyphVertex(9.5, 6.5)], role: GlyphRole.line),
    GlyphPolyline([GlyphVertex(14.5, 3), GlyphVertex(14.5, 6.5)], role: GlyphRole.line),
    GlyphPolyline([GlyphVertex(9.5, 17.5), GlyphVertex(9.5, 21)], role: GlyphRole.line),
    GlyphPolyline([GlyphVertex(14.5, 17.5), GlyphVertex(14.5, 21)], role: GlyphRole.line),
    GlyphPolyline([GlyphVertex(3, 9.5), GlyphVertex(6.5, 9.5)], role: GlyphRole.line),
    GlyphPolyline([GlyphVertex(3, 14.5), GlyphVertex(6.5, 14.5)], role: GlyphRole.line),
    GlyphPolyline([GlyphVertex(17.5, 9.5), GlyphVertex(21, 9.5)], role: GlyphRole.line),
    GlyphPolyline([GlyphVertex(17.5, 14.5), GlyphVertex(21, 14.5)], role: GlyphRole.line),
  ]);

  static const sliders = Glyph([
    GlyphPolyline([GlyphVertex(4, 6.5), GlyphVertex(20, 6.5)], role: GlyphRole.line),
    GlyphPolyline([GlyphVertex(4, 12), GlyphVertex(20, 12)], role: GlyphRole.line),
    GlyphPolyline([GlyphVertex(4, 17.5), GlyphVertex(20, 17.5)], role: GlyphRole.line),
    GlyphCircle(9, 6.5, 2.2, solid: true, role: GlyphRole.line),
    GlyphCircle(15.5, 12, 2.2, solid: true, role: GlyphRole.line),
    GlyphCircle(10.5, 17.5, 2.2, solid: true, role: GlyphRole.line),
  ]);

  // Connectivity
  static const bluetooth = Glyph([
    GlyphPolyline([
      GlyphVertex(7, 7.5),
      GlyphVertex(17, 16.5),
      GlyphVertex(12, 21),
      GlyphVertex(12, 3),
      GlyphVertex(17, 7.5),
      GlyphVertex(7, 16.5),
    ], role: GlyphRole.line),
  ]);

  static const usb = Glyph([
    GlyphPolyline([GlyphVertex(12, 20), GlyphVertex(12, 4)], role: GlyphRole.line),
    GlyphPolyline([GlyphVertex(9, 7), GlyphVertex(12, 4), GlyphVertex(15, 7)], role: GlyphRole.line),
    GlyphPolyline([GlyphVertex(12, 16), GlyphVertex(7.5, 13), GlyphVertex(7.5, 10)], role: GlyphRole.line),
    GlyphPolyline([GlyphVertex(12, 13.5), GlyphVertex(16.5, 11), GlyphVertex(16.5, 8.5)], role: GlyphRole.line),
    GlyphCircle(12, 20, 1.5, solid: true, role: GlyphRole.line),
    GlyphCircle(7.5, 9.2, 1.2, solid: true, role: GlyphRole.line),
  ]);

  static const link = Glyph([
    GlyphPath('M10 13a5 5 0 0 0 7.54.54l3-3a5 5 0 0 0-7.07-7.07l-1.72 1.71', role: GlyphRole.line),
    GlyphPath('M14 11a5 5 0 0 0-7.54-.54l-3 3a5 5 0 0 0 7.07 7.07l1.71-1.71', role: GlyphRole.line),
  ]);

  static const unlink = Glyph([
    GlyphPath('M18.84 12.25l1.72-1.71a5 5 0 0 0-7.07-7.07l-1.72 1.71', role: GlyphRole.line),
    GlyphPath('M5.16 11.75l-1.72 1.71a5 5 0 0 0 7.07 7.07l1.71-1.71', role: GlyphRole.line),
    GlyphPolyline([GlyphVertex(3.5, 3.5), GlyphVertex(20.5, 20.5)], role: GlyphRole.line),
  ]);

  // Actions
  static const refresh = Glyph([
    GlyphPath('M20 11a8 8 0 0 0-14.3-4.6L4 8', role: GlyphRole.line),
    GlyphPolyline([GlyphVertex(4, 3.8), GlyphVertex(4, 8), GlyphVertex(8.2, 8)], role: GlyphRole.line),
    GlyphPath('M4 13a8 8 0 0 0 14.3 4.6L20 16', role: GlyphRole.line),
    GlyphPolyline([GlyphVertex(20, 20.2), GlyphVertex(20, 16), GlyphVertex(15.8, 16)], role: GlyphRole.line),
  ]);

  static const rotateCcw = Glyph([
    GlyphPath('M3.5 12a8.5 8.5 0 1 0 2.5-6L3.5 8.5', role: GlyphRole.line),
    GlyphPolyline([GlyphVertex(3.5, 3.8), GlyphVertex(3.5, 8.5), GlyphVertex(8.2, 8.5)], role: GlyphRole.line),
  ]);

  static const add = Glyph([
    GlyphPolyline([GlyphVertex(12, 5), GlyphVertex(12, 19)], role: GlyphRole.line),
    GlyphPolyline([GlyphVertex(5, 12), GlyphVertex(19, 12)], role: GlyphRole.line),
  ]);

  static const remove = Glyph([
    GlyphPolyline([GlyphVertex(5, 12), GlyphVertex(19, 12)], role: GlyphRole.line),
  ]);

  static const play = Glyph([
    GlyphPolyline([
      GlyphVertex(7, 4.5, 1),
      GlyphVertex(19.5, 12, 1),
      GlyphVertex(7, 19.5, 1),
    ], closed: true),
  ]);

  static const pause = Glyph([
    GlyphBox(6, 4.5, 10, 19.5, 1.5),
    GlyphBox(14, 4.5, 18, 19.5, 1.5),
  ]);

  static const stop = Glyph([
    GlyphBox(5.5, 5.5, 18.5, 18.5, 2.5),
  ]);

  static const send = Glyph([
    GlyphPolyline([
      GlyphVertex(21, 3),
      GlyphVertex(14.5, 21),
      GlyphVertex(10.8, 13.2),
      GlyphVertex(3, 9.5),
    ], closed: true),
    GlyphPolyline([
      GlyphVertex(10.8, 13.2),
      GlyphVertex(21, 3),
    ], role: GlyphRole.detail),
  ]);

  static const download = Glyph([
    GlyphPolyline([GlyphVertex(12, 3.5), GlyphVertex(12, 15)], role: GlyphRole.line),
    GlyphPolyline([GlyphVertex(7.5, 10.5), GlyphVertex(12, 15, 0.4), GlyphVertex(16.5, 10.5)], role: GlyphRole.line),
    GlyphPath('M4 16v2.5A2.5 2.5 0 0 0 6.5 21h11a2.5 2.5 0 0 0 2.5-2.5V16', role: GlyphRole.line),
  ]);

  static const save = Glyph([
    GlyphPath(
      'M19 21H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h11l5 5v11a2 2 0 0 1-2 2Z',
    ),
    GlyphBox(8, 13, 16, 21, 1, role: GlyphRole.detail),
    GlyphBox(7.5, 3, 14.5, 7.5, 1, role: GlyphRole.detail),
  ]);

  static const trash = Glyph([
    GlyphPolyline([GlyphVertex(3.5, 6.5), GlyphVertex(20.5, 6.5)], role: GlyphRole.line),
    GlyphPath('M8.5 6.5V4.5A1.5 1.5 0 0 1 10 3h4a1.5 1.5 0 0 1 1.5 1.5v2', role: GlyphRole.line),
    GlyphPath('M6 6.5l1 12.5A2 2 0 0 0 9 21h6a2 2 0 0 0 2-2l1-12.5', role: GlyphRole.line),
    GlyphPolyline([GlyphVertex(10, 11), GlyphVertex(10, 16.5)], role: GlyphRole.detail),
    GlyphPolyline([GlyphVertex(14, 11), GlyphVertex(14, 16.5)], role: GlyphRole.detail),
  ]);

  static const history = Glyph([
    GlyphPath('M3.5 12a8.5 8.5 0 1 0 2.5-6L3.5 8.5', role: GlyphRole.line),
    GlyphPolyline([GlyphVertex(3.5, 3.8), GlyphVertex(3.5, 8.5), GlyphVertex(8.2, 8.5)], role: GlyphRole.line),
    GlyphPolyline([GlyphVertex(12, 7.5), GlyphVertex(12, 12), GlyphVertex(15.2, 13.8)], role: GlyphRole.line),
  ]);

  static const externalLink = Glyph([
    GlyphPath('M15 3.5h5.5V9', role: GlyphRole.line),
    GlyphPolyline([GlyphVertex(10.5, 13.5), GlyphVertex(20.5, 3.5)], role: GlyphRole.line),
    GlyphPath('M18 13.5v4.5a2.5 2.5 0 0 1-2.5 2.5h-9A2.5 2.5 0 0 1 4 18V9a2.5 2.5 0 0 1 2.5-2.5H11', role: GlyphRole.line),
  ]);

  static const shuffle = Glyph([
    GlyphPolyline([GlyphVertex(16.5, 4), GlyphVertex(20.5, 4), GlyphVertex(20.5, 8)], role: GlyphRole.line),
    GlyphPolyline([GlyphVertex(4, 20), GlyphVertex(20.5, 4)], role: GlyphRole.line),
    GlyphPolyline([GlyphVertex(20.5, 16), GlyphVertex(20.5, 20), GlyphVertex(16.5, 20)], role: GlyphRole.line),
    GlyphPolyline([GlyphVertex(14.5, 14.5), GlyphVertex(20.5, 20)], role: GlyphRole.line),
    GlyphPolyline([GlyphVertex(4, 4), GlyphVertex(9.5, 9.5)], role: GlyphRole.line),
  ]);

  static const wand = Glyph([
    GlyphPolyline([GlyphVertex(4.5, 19.5), GlyphVertex(18.5, 5.5)], role: GlyphRole.line),
    GlyphPolyline([GlyphVertex(14.5, 3), GlyphVertex(15, 5), GlyphVertex(17, 5.5)], role: GlyphRole.line),
    GlyphPolyline([GlyphVertex(8.5, 5), GlyphVertex(9.5, 6.5)], role: GlyphRole.line),
    GlyphPolyline([GlyphVertex(19, 11.5), GlyphVertex(17.5, 12.5)], role: GlyphRole.line),
  ]);

  // Appearance & status
  static const sun = Glyph([
    GlyphCircle(12, 12, 4.2),
    GlyphPolyline([GlyphVertex(12, 2.5), GlyphVertex(12, 4.8)], role: GlyphRole.line),
    GlyphPolyline([GlyphVertex(12, 19.2), GlyphVertex(12, 21.5)], role: GlyphRole.line),
    GlyphPolyline([GlyphVertex(4.9, 4.9), GlyphVertex(6.5, 6.5)], role: GlyphRole.line),
    GlyphPolyline([GlyphVertex(17.5, 17.5), GlyphVertex(19.1, 19.1)], role: GlyphRole.line),
    GlyphPolyline([GlyphVertex(2.5, 12), GlyphVertex(4.8, 12)], role: GlyphRole.line),
    GlyphPolyline([GlyphVertex(19.2, 12), GlyphVertex(21.5, 12)], role: GlyphRole.line),
    GlyphPolyline([GlyphVertex(4.9, 19.1), GlyphVertex(6.5, 17.5)], role: GlyphRole.line),
    GlyphPolyline([GlyphVertex(17.5, 6.5), GlyphVertex(19.1, 4.9)], role: GlyphRole.line),
  ]);

  static const moon = Glyph([
    GlyphPath('M20.2 14.4A8.4 8.4 0 0 1 9.6 3.8a8.5 8.5 0 1 0 10.6 10.6Z'),
  ]);

  static const contrast = Glyph([
    GlyphCircle(12, 12, 8.8),
    GlyphPath('M12 3.2A8.8 8.8 0 0 1 12 20.8Z', solid: true, role: GlyphRole.detail),
  ]);

  static const layers = Glyph([
    GlyphPolyline([
      GlyphVertex(12, 3),
      GlyphVertex(21, 7.8),
      GlyphVertex(12, 12.6),
      GlyphVertex(3, 7.8),
    ], closed: true),
    GlyphPolyline([
      GlyphVertex(3, 12.2),
      GlyphVertex(12, 17),
      GlyphVertex(21, 12.2),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(3, 16.2),
      GlyphVertex(12, 21),
      GlyphVertex(21, 16.2),
    ], role: GlyphRole.line),
  ]);

  static const palette = Glyph([
    GlyphPath(
      'M12 2.8a9.2 9.2 0 1 0 0 18.4c1.3 0 2.1-.9 2.1-2 0-.6-.2-1.1-.6-1.5'
      '-.4-.4-.6-.9-.6-1.4 0-1.1.9-2 2-2h2.2a4.1 4.1 0 0 0 4.1-4.1'
      'C21.2 6.1 17 2.8 12 2.8Z',
    ),
    GlyphCircle(7.5, 11.5, 1.1, solid: true, role: GlyphRole.detail),
    GlyphCircle(9.8, 7.6, 1.1, solid: true, role: GlyphRole.detail),
    GlyphCircle(14.2, 7.6, 1.1, solid: true, role: GlyphRole.detail),
    GlyphCircle(16.6, 11.2, 1.1, solid: true, role: GlyphRole.detail),
  ]);

  static const info = Glyph([
    GlyphCircle(12, 12, 9),
    GlyphPolyline([GlyphVertex(12, 11), GlyphVertex(12, 16.2)], role: GlyphRole.detail),
    GlyphCircle(12, 7.7, 1.0, solid: true, role: GlyphRole.detail),
  ]);

  static const shieldCheck = Glyph([
    GlyphPath('M12 2.8L4.5 6v5.8c0 4.9 3.2 8.7 7.5 9.8 4.3-1.1 7.5-4.9 7.5-9.8V6L12 2.8Z'),
    GlyphPolyline([GlyphVertex(8.8, 12.2), GlyphVertex(11.1, 14.5), GlyphVertex(15.5, 9.8)], role: GlyphRole.detail),
  ]);

  static const globe = Glyph([
    GlyphCircle(12, 12, 9),
    GlyphOval(8.2, 3, 15.8, 21, role: GlyphRole.detail),
    GlyphPolyline([GlyphVertex(3.4, 12), GlyphVertex(20.6, 12)], role: GlyphRole.detail),
  ]);

  static const warning = Glyph([
    GlyphPath('M10.3 4.3L2.8 17.5a2 2 0 0 0 1.7 3h15a2 2 0 0 0 1.7-3L13.7 4.3a2 2 0 0 0-3.4 0Z'),
    GlyphPolyline([GlyphVertex(12, 9.5), GlyphVertex(12, 13.5)], role: GlyphRole.detail),
    GlyphCircle(12, 16.8, 0.95, solid: true, role: GlyphRole.detail),
  ]);

  static const checkCircle = Glyph([
    GlyphCircle(12, 12, 9),
    GlyphPolyline([GlyphVertex(8.2, 12.3), GlyphVertex(10.8, 14.9), GlyphVertex(16, 9.5)], role: GlyphRole.detail),
  ]);

  static const sparkles = Glyph([
    GlyphPath('M12 3l1.7 5.3L19 10l-5.3 1.7L12 17l-1.7-5.3L5 10l5.3-1.7L12 3Z'),
    GlyphPolyline([GlyphVertex(19.2, 16.5), GlyphVertex(19.2, 20.5)], role: GlyphRole.line),
    GlyphPolyline([GlyphVertex(17.2, 18.5), GlyphVertex(21.2, 18.5)], role: GlyphRole.line),
  ]);

  static const fileArchive = Glyph([
    GlyphPath('M14.5 3H6.5A2 2 0 0 0 4.5 5v14a2 2 0 0 0 2 2h11a2 2 0 0 0 2-2V8Z'),
    GlyphPolyline([GlyphVertex(14.5, 3), GlyphVertex(14.5, 8), GlyphVertex(19.5, 8)], role: GlyphRole.detail),
    GlyphPolyline([GlyphVertex(10.5, 11.5), GlyphVertex(10.5, 16.5)], role: GlyphRole.detail),
  ]);

  static const touch = Glyph([
    GlyphPath('M9 12V6a2 2 0 1 1 4 0v5h1.5a2 2 0 0 1 2 2v1a6 6 0 0 1-6 6H9a5 5 0 0 1-5-5v-2a2 2 0 0 1 4 0', role: GlyphRole.line),
    GlyphPolyline([GlyphVertex(11, 2.5), GlyphVertex(11, 3.2)], role: GlyphRole.line),
  ]);

  static const filter = Glyph([
    GlyphPolyline([GlyphVertex(4, 7), GlyphVertex(20, 7)], role: GlyphRole.line),
    GlyphPolyline([GlyphVertex(7, 12), GlyphVertex(17, 12)], role: GlyphRole.line),
    GlyphPolyline([GlyphVertex(10, 17), GlyphVertex(14, 17)], role: GlyphRole.line),
  ]);

  static const packageCheck = Glyph([
    GlyphPath('M20 8.5L12 4 4 8.5v7L12 20l8-4.5v-7Z'),
    GlyphPolyline([GlyphVertex(4, 8.5), GlyphVertex(12, 13), GlyphVertex(20, 8.5)], role: GlyphRole.detail),
    GlyphPolyline([GlyphVertex(12, 13), GlyphVertex(12, 20)], role: GlyphRole.detail),
  ]);
}
