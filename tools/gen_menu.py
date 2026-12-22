#!/usr/bin/env python3
"""Generate the Options menu of the Street Fighter II core.

The menu text (OPTM_ITEMS), the group table (OPTM_GROUPS) and the menu bit
indices that the VHDL uses (C_MENU_* in globals.vhd) must stay in sync: every
inserted or deleted line shifts all indices below it, and nothing checks this
at build time. This script writes all three from one description and patches
them into CORE/vhdl/config.vhd and CORE/vhdl/globals.vhd between the
"-- BEGIN GENERATED MENU" / "-- END GENERATED MENU" markers.

Run it from the repository root after changing MENU below:
    python3 tools/gen_menu.py
If the number of lines changes, regenerate the m2mcfg settings file
(M2M/tools/make_config.sh) because its size is OPTM_SIZE bytes.
"""
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

# Entry kinds:
#   ('head', text)                     headline
#   ('line',)                          separator
#   ('close', text)                    close menu
#   ('toggle', text, const, default)   single-select on/off item
#   ('sub', text, headline, const_prefix, [(item_text, const_suffix, default), ...])
#                                      submenu with one choice group
MENU = [
    ('head', "SF2' Champion Edition"),
    ('line',),
    # Video
    ('sub', 'HDMI: %s', 'HDMI Mode', 'C_MENU_HDMI', [
        ('720p 50 Hz 16:9',  '16_9_50',  False),
        ('720p 60 Hz 16:9',  '16_9_60',  True),
        ('576p 50 Hz 4:3',   '4_3_50',   False),
        ('576p 50 Hz 5:4',   '5_4_50',   False),
        ('640x480 60 Hz',    '640_60',   False),
        ('720x480 59.94 Hz', '720_5994', False),
        ('800x600 60 Hz',    '800_60',   False),
    ]),
    ('toggle', 'HDMI: CRT emulation', 'C_MENU_CRT_EMULATION', False),
    ('toggle', 'HDMI: Zoom-in',       'C_MENU_HDMI_ZOOM',     False),
    ('sub', 'VGA: %s', 'VGA Mode', 'C_MENU_VGA', [
        ('Standard',          'STD',      True),
        ('15 kHz HS/VS',      '15KHZHSVS', False),
        ('15 kHz CSync',      '15KHZCS',  False),
    ]),
    ('line',),
    ('toggle', 'Flip joystick ports', 'C_MENU_FLIP_JOYS', False),
    # SNES pad on a Trap Them adapter: R4 to R6 only (open-drain port drivers)
    ('toggle', 'SNES pad port 1 (R4+)', 'C_MENU_SNES1', False),
    ('toggle', 'SNES pad port 2 (R4+)', 'C_MENU_SNES2', False),
    ('line',),
    # DIP switches (MAME capcom/cps1.cpp, sf2; defaults as the jtcps1 MRA: ff,fc,9f)
    ('sub', 'Difficulty: %s', 'Difficulty', 'C_MENU_DIFF', [
        ('1 (Easiest)', '1', False),
        ('2',           '2', False),
        ('3',           '3', False),
        ('4 (Normal)',  '4', True),
        ('5',           '5', False),
        ('6',           '6', False),
        ('7',           '7', False),
        ('8 (Hardest)', '8', False),
    ]),
    ('toggle', 'Free play',      'C_MENU_FREEPLAY',  False),
    ('toggle', 'Demo sounds',    'C_MENU_DEMOSND',   True),
    ('toggle', 'Allow continue', 'C_MENU_CONTINUE',  True),
    ('toggle', 'Flip screen',    'C_MENU_FLIP',      False),
    ('toggle', 'Test mode',      'C_MENU_TESTMODE',  False),
    ('toggle', 'Turbo 68000',    'C_MENU_TURBO',     False),
    ('line',),
    ('close', 'Close Menu'),
]


def build():
    items, groups, consts = [], [], []
    group_id = 0
    visible = 0          # lines of the main menu level (for OPTM_DY)
    start_set = False
    width = 0

    def add(text, group, comment):
        items.append(text)
        groups.append((group, comment))

    for e in MENU:
        kind = e[0]
        if kind == 'head':
            add(' %s\\n' % e[1], 'OPTM_G_TEXT + OPTM_G_HEADLINE', 'Headline "%s"' % e[1])
            visible += 1
        elif kind == 'line':
            add('\\n', 'OPTM_G_LINE', 'Line')
            visible += 1
        elif kind == 'close':
            add(' %s\\n' % e[1], 'OPTM_G_CLOSE', e[1])
            visible += 1
        elif kind == 'toggle':
            _, text, const, default = e
            group_id += 1
            g = '%d + OPTM_G_SINGLESEL' % group_id
            if default:
                g += ' + OPTM_G_STDSEL'
            if not start_set:
                g += ' + OPTM_G_START'
                start_set = True
            consts.append((const, len(items)))
            add(' %s\\n' % text, g, text)
            visible += 1
            width = max(width, len(text) + 1)
        elif kind == 'sub':
            _, text, headline, prefix, choices = e
            group_id += 1
            g = 'OPTM_G_SUBMENU'
            if not start_set:
                g += ' + OPTM_G_START'
                start_set = True
            add(' %s\\n' % text, g, 'Submenu "%s"' % text)
            visible += 1
            add(' %s\\n' % headline, 'OPTM_G_TEXT + OPTM_G_HEADLINE', 'Headline "%s"' % headline)
            add('\\n', 'OPTM_G_LINE', 'Line')
            for ctext, suffix, default in choices:
                # The Shell first draws the line with "%s" and then prints the selected
                # item over it without clearing the rest, so an item of one character
                # would leave the "s" on screen ("Lives: 3s"). Pad to two characters.
                ctext = ctext.ljust(2)
                g = '%d' % group_id
                if default:
                    g += ' + OPTM_G_STDSEL'
                consts.append(('%s_%s' % (prefix, suffix), len(items)))
                add(' %s\\n' % ctext, g, ctext)
                width = max(width, len(text) - 2 + len(ctext) + 1, len(ctext) + 1)
            add('\\n', 'OPTM_G_LINE', 'Line')
            add(' Back to main menu\\n', 'OPTM_G_CLOSE + OPTM_G_SUBMENU', 'Back / end of submenu')
            width = max(width, len(' Back to main menu'))
    return items, groups, consts, visible, width + 1


def vhdl_config(items, groups, visible, width):
    n = len(items)
    out = []
    out.append('constant OPTM_SIZE         : natural := %d;  -- generated by tools/gen_menu.py' % n)
    out.append('constant OPTM_DX           : natural := %d;' % width)
    out.append('constant OPTM_DY           : natural := %d;' % visible)
    out.append('')
    out.append('constant OPTM_ITEMS        : string :=')
    out.append('')
    for i, t in enumerate(items):
        sep = ';' if i == n - 1 else ' &'
        out.append('   "%s"%s' % (t, sep))
    out.append('')
    out.append('-- !!! DO NOT TOUCH !!!')
    out.append('type OPTM_GTYPE is array (0 to OPTM_SIZE - 1) of integer range 0 to 2**OPTM_GTC- 1;')
    out.append('')
    out.append('constant OPTM_GROUPS       : OPTM_GTYPE := (')
    for i, (g, c) in enumerate(groups):
        sep = '' if i == n - 1 else ','
        out.append(('   %-50s -- %3d: %s' % (g + sep, i, c)).rstrip())
    out.append(');')
    return '\n'.join(out)


def vhdl_globals(consts):
    out = ['-- Options menu bit indices: generated by tools/gen_menu.py, do not edit by hand']
    for name, idx in consts:
        out.append('constant %-26s : natural := %d;' % (name, idx))
    return '\n'.join(out)


def patch(path, text):
    s = path.read_text()
    new, n = re.subn(r'(-- BEGIN GENERATED MENU\n).*?(-- END GENERATED MENU)',
                     lambda m: m.group(1) + text + '\n' + m.group(2), s, flags=re.S)
    if n != 1:
        raise SystemExit('%s: generated-menu markers not found' % path)
    path.write_text(new)


def main():
    items, groups, consts, visible, width = build()
    patch(ROOT / 'CORE/vhdl/config.vhd', vhdl_config(items, groups, visible, width))
    patch(ROOT / 'CORE/vhdl/globals.vhd', vhdl_globals(consts))
    print('OPTM_SIZE=%d OPTM_DX=%d OPTM_DY=%d, %d menu constants' % (len(items), width, visible, len(consts)))


if __name__ == '__main__':
    main()
