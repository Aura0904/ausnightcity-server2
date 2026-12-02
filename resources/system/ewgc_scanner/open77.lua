resource "ewgc_scanner"
version "1.0.0"
auto_start true
reload_policy "reconnect"

dependency "open77_contextmenu >=1.2.0"
dependency "open77_quickhack >=0.1.0"
dependency "open77_doors >=1.2.0"
permissions { "local.events", "network.events", "world.doors" }
client_script "client.lua"
