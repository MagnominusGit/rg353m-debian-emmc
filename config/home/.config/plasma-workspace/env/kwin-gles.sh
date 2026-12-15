# Panfrost exposes desktop GL only as a 3.1 core profile, which breaks KWin QML
# effects such as the mobile task switcher (black screen). Use OpenGL ES instead.
# Remove this file to go back to desktop OpenGL.
export KWIN_COMPOSE=O2ES
