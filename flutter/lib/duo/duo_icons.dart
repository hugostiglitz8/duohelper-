// DuoDesk: icons drawn in the owner's Figma file (DuoDesk UI, 2026-12-21) that
// Material doesn't have. Path data copied from figma-handoff/icons/*.svg in
// the notes folder. Colour comes from the surrounding IconTheme.

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

class DuoSvg {
  /// Three lines: the front app's menus.
  static const menu =
      '<svg width="24" height="24" viewBox="0 0 24 24" fill="none" xmlns="http://www.w3.org/2000/svg"><path d="M4 6.5H20M4 12H20M4 17.5H20" stroke="#1C1C1E" stroke-width="2" stroke-linecap="round"/></svg>';
  static const arrowKeys =
      '<svg width="33" height="26" viewBox="0 0 33 26" fill="none" xmlns="http://www.w3.org/2000/svg"><path fill-rule="evenodd" d="M7.69714 14.4543C8.80862 14.4543 9.70984 15.3556 9.70984 16.467V21.6418C9.70968 22.7532 8.80852 23.6545 7.69714 23.6545H2.52234C1.41104 23.6544 0.5098 22.7531 0.509644 21.6418V16.467C0.509644 15.3556 1.41094 14.4544 2.52234 14.4543H7.69714ZM18.8212 14.4543C19.9325 14.4545 20.8329 15.3557 20.8329 16.467V21.6418C20.8327 22.7531 19.9324 23.6544 18.8212 23.6545H13.6454C12.5342 23.6543 11.6338 22.753 11.6337 21.6418V16.4661C11.6339 15.355 12.5343 14.4546 13.6454 14.4543H18.8212ZM29.9374 14.4543C31.0489 14.4543 31.9501 15.3556 31.9501 16.467V21.6418C31.9499 22.7532 31.0488 23.6545 29.9374 23.6545H24.7626C23.6512 23.6545 22.75 22.7532 22.7499 21.6418V16.467C22.7499 15.3556 23.6511 14.4543 24.7626 14.4543H29.9374ZM14.0145 17.8079L16.2225 21.5901L18.4315 17.8079H14.0145ZM2.58484 19.0686L6.36707 21.2766V16.8606L2.58484 19.0686ZM26.0858 21.2766L29.868 19.0686L26.0858 16.8606V21.2766ZM18.8212 2.12524C19.9324 2.12541 20.8328 3.02668 20.8329 4.13794V9.31274C20.8329 10.4241 19.9325 11.3253 18.8212 11.3254H13.6454C12.5341 11.3252 11.6337 10.4241 11.6337 9.31274V4.13794C11.6338 3.02673 12.5342 2.12549 13.6454 2.12524H18.8212ZM14.0145 8.00415H18.4315L16.2225 4.22192L14.0145 8.00415Z" fill="#1C1C1E"/></svg>';
  static const caretDown =
      '<svg width="24" height="23" viewBox="0 0 24 23" fill="none" xmlns="http://www.w3.org/2000/svg"><path d="M5.01599 8.8272L6.42199 7.47979L12 12.8254L17.578 7.47979L18.984 8.8272L12 15.5202L5.01599 8.8272Z" fill="#1C1C1E"/></svg>';
  static const caretUp =
      '<svg width="24" height="24" viewBox="0 0 24 24" fill="none" xmlns="http://www.w3.org/2000/svg"><path d="M5.01599 14.789L6.42199 16.195L12 10.617L17.578 16.195L18.984 14.789L12 7.80499L5.01599 14.789Z" fill="#1C1C1E"/></svg>';
  static const paste =
      '<svg width="24" height="24" viewBox="0 0 24 24" fill="none" xmlns="http://www.w3.org/2000/svg"><path d="M18.984 2.016H15.5153C15.0934 2.016 14.7298 1.74149 14.5029 1.38578C13.9717 0.5532 13.0622 0 12 0C10.9378 0 10.0283 0.5532 9.49711 1.38578C9.27015 1.74149 8.90659 2.016 8.48465 2.016H5.016C3.891 2.016 3 2.906 3 3.984V20.016C3 21.094 3.891 21.984 5.016 21.984H18.984C20.109 21.984 21 21.094 21 20.016V3.984C21 2.906 20.109 2.016 18.984 2.016ZM12 2.016C12.562 2.016 12.984 2.438 12.984 3C12.984 3.562 12.562 3.984 12 3.984C11.438 3.984 11.016 3.562 11.016 3C11.016 2.438 11.438 2.016 12 2.016ZM18.984 19.016C18.984 19.5683 18.5363 20.016 17.984 20.016H6.016C5.46372 20.016 5.016 19.5683 5.016 19.016V4.968C5.016 4.42455 5.45655 3.984 6 3.984C6.54345 3.984 6.984 4.42455 6.984 4.968V5.984C6.984 6.53628 7.43172 6.984 7.984 6.984H16.016C16.5683 6.984 17.016 6.53628 17.016 5.984V4.968C17.016 4.42455 17.4566 3.984 18 3.984C18.5434 3.984 18.984 4.42455 18.984 4.968V19.016Z" fill="#1C1C1E"/></svg>';
  static const redo =
      '<svg width="24" height="24" viewBox="0 0 24 24" fill="none" xmlns="http://www.w3.org/2000/svg"><path d="M19.0163 8.20895C17.0391 8.20895 12.5085 8.20895 10.2037 8.20895C7.32262 8.20895 4.01788 10.0732 4.01788 12.9542C4.01788 15.8353 7.32262 17.869 10.2037 17.869H13.6779" stroke="#1C1C1E" stroke-width="1.8" stroke-linecap="round"/><path d="M15.1184 4.14157L19.0163 8.20894L15.1184 12.361" stroke="#1C1C1E" stroke-width="1.8" stroke-linecap="round"/></svg>';
  static const fillWindow =
      '<svg width="24" height="24" viewBox="0 0 24 24" fill="none" xmlns="http://www.w3.org/2000/svg"><rect x="1.99" y="4.01" width="20.02" height="15.98" rx="2" stroke="#1C1C1E" stroke-width="2.016"/><path d="M13.2 7.6H18.4V12.8M18 8L13.6 12.4M10.8 16.4H5.6V11.2M6 16L10.4 11.6" stroke="#1C1C1E" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"/></svg>';

  /// The window button: a window with three dots, top left, as on a Mac.
  static const window =
      '<svg width="24" height="24" viewBox="0 0 24 24" fill="none" xmlns="http://www.w3.org/2000/svg"><rect x="3" y="3" width="18" height="18" rx="4" stroke="#1C1C1E" stroke-width="2"/><circle cx="6.7" cy="7.6" r="1.15" fill="#1C1C1E"/><circle cx="9.9" cy="7.6" r="1.15" fill="#1C1C1E"/><circle cx="13.1" cy="7.6" r="1.15" fill="#1C1C1E"/></svg>';

  /// The toolbar button, drawn by the owner: a long bar with its buttons.
  static const toolbar =
      '<svg width="24" height="24" viewBox="0 0 24 24" fill="none" xmlns="http://www.w3.org/2000/svg"><rect x="1.5" y="7" width="21" height="10" rx="2" stroke="#1C1C1E" stroke-width="1.8"/><g fill="#1C1C1E"><rect x="4" y="10.5" width="2.5" height="3" rx="0.5"/><rect x="7.5" y="10.5" width="2.5" height="3" rx="0.5"/><rect x="11" y="10.5" width="5.5" height="3" rx="0.5"/><rect x="17.5" y="10.5" width="2.5" height="3" rx="0.5"/></g></svg>';

  /// The snap button: a window in the upper half, room for one below. And the
  /// way back, one that fills it.
  static const snap =
      '<svg width="24" height="24" viewBox="0 0 24 24" fill="none" xmlns="http://www.w3.org/2000/svg"><rect x="5" y="2.5" width="14" height="19" rx="3" stroke="#1C1C1E" stroke-width="1.8"/><rect x="7.3" y="4.8" width="9.4" height="6.4" rx="1.2" fill="#1C1C1E"/><path d="M12 14V19M9.5 16.5H14.5" stroke="#1C1C1E" stroke-width="1.6" stroke-linecap="round"/></svg>';
  static const unsnap =
      '<svg width="24" height="24" viewBox="0 0 24 24" fill="none" xmlns="http://www.w3.org/2000/svg"><rect x="5" y="2.5" width="14" height="19" rx="3" stroke="#1C1C1E" stroke-width="1.8"/><rect x="7.3" y="4.8" width="9.4" height="14.4" rx="1.2" fill="#1C1C1E"/></svg>';

  /// The windows button: two sheets, the front one with room for a number.
  static const windows =
      '<svg width="24" height="24" viewBox="0 0 24 24" fill="none" xmlns="http://www.w3.org/2000/svg"><rect x="2" y="7" width="15" height="15" rx="4" stroke="#1C1C1E" stroke-width="1.8"/><path d="M7 4.6C7.5 3 8.8 2 10.4 2H18C20.2 2 22 3.8 22 6V13.6C22 15.2 21 16.5 19.4 17" stroke="#1C1C1E" stroke-width="1.8" stroke-linecap="round"/></svg>';
  static const trackpad =
      '<svg width="24" height="24" viewBox="0 0 24 24" fill="none" xmlns="http://www.w3.org/2000/svg"><rect x="2" y="4" width="20" height="16" rx="3" stroke="#1C1C1E" stroke-width="2"/><path d="M2.5 15H21.5M12 15V19.5" stroke="#1C1C1E" stroke-width="1.8"/></svg>';
  static const showDock =
      '<svg width="24" height="24" viewBox="0 0 24 24" fill="none" xmlns="http://www.w3.org/2000/svg"><path d="M21 3H3.00001C1.92201 3 0.984009 3.891 0.984009 5.016V18.984C0.984009 20.109 1.92201 21 3.00001 21H21C22.078 21 23.016 20.109 23.016 18.984V5.016C23.016 3.891 22.078 3 21 3ZM21 17.984C21 18.5363 20.5523 18.984 20 18.984H4.00001C3.44772 18.984 3.00001 18.5363 3.00001 17.984V6.016C3.00001 5.46372 3.44772 5.016 4.00001 5.016H20C20.5523 5.016 21 5.46372 21 6.016V17.984ZM5.01601 16C5.01601 15.4477 5.46372 15 6.01601 15H17.984C18.5363 15 18.984 15.4477 18.984 16V17C18.984 17.5523 18.5363 18 17.984 18H6.01601C5.46372 18 5.01601 17.5523 5.01601 17V16Z" fill="#1C1C1E"/></svg>';
  static const undo =
      '<svg width="24" height="24" viewBox="0 0 24 24" fill="none" xmlns="http://www.w3.org/2000/svg"><path d="M4.01788 8.20895C5.99507 8.20895 10.5257 8.20895 12.8305 8.20895C15.7116 8.20895 19.0163 10.0732 19.0163 12.9542C19.0163 15.8353 15.7116 17.8689 12.8305 17.8689H9.3563" stroke="#1C1C1E" stroke-width="1.8" stroke-linecap="round"/><path d="M7.91577 4.14158L4.01788 8.20895L7.91577 12.361" stroke="#1C1C1E" stroke-width="1.8" stroke-linecap="round"/></svg>';
}

/// One of the [DuoSvg] icons, tinted with the current icon colour.
class DuoSvgIcon extends StatelessWidget {
  final String svg;
  final double width;
  final double? height;
  final Color? color;
  const DuoSvgIcon(this.svg,
      {super.key, required this.width, this.height, this.color});

  @override
  Widget build(BuildContext context) {
    final c = color ?? IconTheme.of(context).color ?? Colors.white;
    return SvgPicture.string(svg,
        width: width,
        height: height ?? width,
        colorFilter: ColorFilter.mode(c, BlendMode.srcIn));
  }
}
