resource "open77_inventory"
version "0.1.0"
auto_start true
reload_policy "reconnect"

dependency "open77_equipment >=0.3.0"
server_script "server.lua"
client_script "client.lua"
web_ui_page "web/index.html"
web_ui_auto_create false
web_files { "web/**" }
permissions { "database.access", "input.actions", "input.blockAll", "camera.script", "world.transform", "local.events", "network.events", "player.equipment.read", "player.weapons.read", "players.life.read", "player.cyberware.read", "players.cyberware.read" }
