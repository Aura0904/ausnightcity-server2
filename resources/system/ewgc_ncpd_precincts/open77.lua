resource "ewgc_ncpd_precincts"
version "1.0.0"
auto_start true
reload_policy "reconnect"

dependency "open77_interactions >=0.1.0"
dependency "open77_contextmenu >=1.2.0"
dependency "open77_doors >=1.2.0"
dependency "open77_quickhack >=0.1.0"
dependency "ewgc_lockable >=1.0.0"
dependency "archivexl >=1.28.6"
dependency "tweakxl >=1.12.2"
preload_mod "dist/NCPD-V-Wardrobe-1.0.4.zip"
permission "clothing.register"
shared_script "wardrobe.lua"
server_script "server.lua"
client_script "client.lua"
web_ui_page "web/index.html"
web_ui_auto_create false
web_files { "web/**" }

permissions { "state.write", "database.access", "acl.read", "local.events", "network.events",
    "players.read", "players.life.read", "players.teleport", "world.markers", "world.debug", "world.vehicles", "world.npcs", "player.equipment.edit", "player.equipment.read", "camera.script", "world.transform", "world.query", "world.doors" }
