resource "ewgc_vehicle_first_person"
version "1.0.0"
open77_version ">=0.0.1"
auto_start true
reload_policy "reconnect"
preload_mod "dist/ewgc_vehicle_first_person-1.0.0.zip"
server_script "server.lua"
