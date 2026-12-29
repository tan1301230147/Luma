import 'package:flutter/painting.dart' show AssetImage;
import 'package:flutter_lucide/flutter_lucide.dart';

/// Shared application actions. Select icons at https://lucide.dev/icons/.
/// Keep direct Lucide references here so all surfaces use the same symbols.
abstract final class LumaIcons {
  // Common actions
  static const speech = LucideIcons.volume_2;
  static const muted = LucideIcons.volume_x;
  static const copy = LucideIcons.copy;
  static const share = LucideIcons.share_2;
  static const fullscreen = LucideIcons.maximize;
  static const close = LucideIcons.x;
  static const delete = LucideIcons.trash;
  static const edit = LucideIcons.pencil;
  static const compose = LucideIcons.square_pen;
  static const add = LucideIcons.plus;
  static const remove = LucideIcons.minus;
  static const removeItem = LucideIcons.circle_minus;
  static const search = LucideIcons.search;
  static const settings = LucideIcons.settings;
  static const filter = LucideIcons.sliders_horizontal;
  static const more = LucideIcons.ellipsis;
  static const moreVertical = LucideIcons.ellipsis_vertical;
  static const info = LucideIcons.info;
  static const refresh = LucideIcons.refresh_cw;
  static const reset = LucideIcons.rotate_ccw;
  static const externalLink = LucideIcons.external_link;
  static const show = LucideIcons.eye;
  static const hide = LucideIcons.eye_off;

  // Navigation
  static const menu = LucideIcons.menu;
  static const sidebar = LucideIcons.panel_left;
  static const back = LucideIcons.arrow_left;
  static const next = LucideIcons.chevron_right;
  static const previous = LucideIcons.chevron_left;
  static const down = LucideIcons.chevron_down;
  static const up = LucideIcons.chevron_up;
  static const choose = LucideIcons.chevrons_up_down;
  static const arrowUp = LucideIcons.arrow_up;
  static const arrowDown = LucideIcons.arrow_down;
  static const forward = LucideIcons.arrow_right;

  // Selection and status
  static const done = LucideIcons.check;
  static const success = LucideIcons.circle_check;
  static const failure = LucideIcons.circle_x;
  static const stop = LucideIcons.circle_stop;
  static const interrupted = LucideIcons.circle_pause;
  static const play = LucideIcons.play;
  static const checked = LucideIcons.square_check;
  static const unchecked = LucideIcons.square;
  static const selected = LucideIcons.circle_dot;
  static const unselected = LucideIcons.circle;
  static const selectAll = LucideIcons.square_dashed_mouse_pointer;
  static const deselect = LucideIcons.square_dashed;
  static const welcomeStar = LucideIcons.star;
  static const favorite = LucideIcons.heart;
  static const effortOrbit = LucideIcons.orbit;
  static const modelGrip = LucideIcons.grip_horizontal;
  // Filled silhouette of flutter_lucide 1.96.0's heart glyph. See notices/lucide.txt.
  static const favorited = AssetImage('assets/lucide-heart-filled.png');
  static const pin = LucideIcons.pin;
  static const unpin = LucideIcons.pin_off;
  static const archive = LucideIcons.archive;
  static const unarchive = LucideIcons.archive_arrow_up;
  static const tag = LucideIcons.tag;

  // Chat and reading
  static const chat = LucideIcons.message_square;
  static const messages = LucideIcons.messages_square;
  static const assistant = LucideIcons.sparkles;
  static const profile = LucideIcons.user_round;
  static const branch = LucideIcons.git_fork;
  static const history = LucideIcons.rotate_ccw_clock;
  static const contents = LucideIcons.table_of_contents;
  static const lineSpacing = LucideIcons.line_height;
  static const wrap = LucideIcons.text_wrap;
  static const fit = LucideIcons.scan;
  static const checklist = LucideIcons.list_checks;
  static const summary = LucideIcons.text_align_start;
  static const code = LucideIcons.code;

  // Files and services
  static const attachment = LucideIcons.paperclip;
  static const file = LucideIcons.file_text;
  static const article = LucideIcons.newspaper;
  static const pdf = LucideIcons.file_type;
  static const folder = LucideIcons.folder_open;
  static const image = LucideIcons.image;
  static const brokenImage = LucideIcons.image_off;
  static const camera = LucideIcons.camera;
  static const photos = LucideIcons.images;
  static const download = LucideIcons.download;
  static const upload = LucideIcons.upload;
  static const cloudDownload = LucideIcons.cloud_download;
  static const server = LucideIcons.server;
  static const web = LucideIcons.globe;
  static const skills = LucideIcons.puzzle;
  static const network = LucideIcons.network;
  static const diagnostics = LucideIcons.bug;
  static const security = LucideIcons.shield;
  static const approval = LucideIcons.lock_keyhole;
  static const theme = LucideIcons.palette;

  // Usage
  static const wallet = LucideIcons.wallet;
  static const usage = LucideIcons.chart_no_axes_column;
  static const receipt = LucideIcons.receipt_text;
  static const clock = LucideIcons.clock;
  static const timer = LucideIcons.timer;
  static const speed = LucideIcons.gauge;
  static const calendar = LucideIcons.calendar_days;
  static const grid = LucideIcons.grid_2x2;
  static const layers = LucideIcons.layers;
  static const hash = LucideIcons.hash;
}
