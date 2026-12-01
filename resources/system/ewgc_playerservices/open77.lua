resource "ewgc_playerservices"
version "1.0.0"
auto_start true
reload_policy "reconnect"

permissions { "network.events", "local.events" }
server_script "server.lua"
client_script "client.lua"
web_ui_page "web/plate.html"
web_ui_auto_create false
web_files { "web/plate.html", "web/plate.js" }
