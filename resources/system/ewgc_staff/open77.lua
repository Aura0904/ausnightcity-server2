resource "ewgc_staff"
version "1.0.0"
auto_start true
reload_policy "local"
server_script "server.lua"
permissions { "acl.read", "players.read", "network.events" }
client_script "client.lua"
