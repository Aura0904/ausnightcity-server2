resource 'open77_vehicle_plates'
version '0.1.0'
auto_start false
dependency "archivexl >=1.28.0"
reload_policy 'reconnect'
server_script 'server.lua'
preload_mod 'dist/open77_vehicle_plates_original_d4412f3b864f.zip'
