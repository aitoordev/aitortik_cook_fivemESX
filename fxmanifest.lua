fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'cocina_minijuego'
description 'Minijuego de cocina 3D: arrastra hamburguesas a la parrilla y dales la vuelta con la espátula'
version '0.4.0'

dependencies {
    'ox_lib',
    'ox_target'
}

shared_scripts {
    '@ox_lib/init.lua',
    'config.lua'
}

client_script 'client.lua'
server_script 'server.lua'