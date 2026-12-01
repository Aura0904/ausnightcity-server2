resource "ewgc_lockable"
version "1.0.0"
auto_start true
reload_policy "local"

dependency "open77_vehicles >=0.3.2"
permissions { "network.events" }
server_script "server.lua"
client_script "client.lua"
