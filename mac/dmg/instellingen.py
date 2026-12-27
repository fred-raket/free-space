# Free Space - catalogus van schijven, kaarten en projecten
# Copyright (C) 2026 Fred Raket
# Vrije software onder de GNU GPL v3.0 of later, zie LICENSE.
#
# Opmaak van het installatievenster, voor dmgbuild (https://github.com/dmgbuild/dmgbuild, MIT). Zie mac/dmg.sh.
import os

import dmgbuild.core


class _GeenBladwijzer:
    """dmgbuild schrijft naast de alias ook een bladwijzer (pBBk). Daarmee toont Finder op macOS 26 de achtergrond niet."""
    @staticmethod
    def for_file(path):
        return None


dmgbuild.core.Bookmark = _GeenBladwijzer

app = defines["app"]  # noqa: F821  (dmgbuild geeft dit mee)
format = "UDZO"
files = [(app, "Free Space.app")]
symlinks = {"Applications": "/Applications"}
icon = os.path.join(app, "Contents", "Resources", "AppIcon.icns")
background = defines["achtergrond"]  # noqa: F821
window_rect = ((200, 120), (760, 660))
default_view = "icon-view"
show_toolbar = show_status_bar = show_pathbar = show_sidebar = show_tab_view = False
icon_size = 112
text_size = 13
arrange_by = None
# midden van de iconen; de pijl in achtergrond.swift staat ertussen
icon_locations = {"Free Space.app": (215, 148), "Applications": (545, 148)}
