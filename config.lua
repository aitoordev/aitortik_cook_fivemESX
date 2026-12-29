Config = {}

-- Inventario que usa tu servidor: 'ox' / 'ox_inventory', 'esx' o 'qb'
Config.Inventory = 'ox_inventory'

-- Si el minijuego sale mal (todo quemado / cancelado), ¿se pierden los ingredientes?
Config.LoseIngredientsOnFail = true

-- Grupo ACE que puede usar /cocinamenu (configurar estaciones en el juego)
Config.AdminAce = 'group.admin'

-- Estaciones POR DEFECTO: solo se usan la primera vez, para crear el archivo stations.json.
-- A partir de ahí las estaciones se gestionan con /cocinamenu (el archivo manda sobre esto).
-- Para volver a empezar desde esta lista, borra stations.json y reinicia el recurso.
-- coords = punto en el SUELO donde va la parrilla; heading = hacia dónde "mira" la parrilla
Config.Stations = {
    {
        coords  = vec3(447.0459, -987.4119, 30.6876), -- Cambia esto a tu cocina
        heading = 0.0,
    },
}

-- Freidora de patatas
Config.Fryer = {
    model         = `prop_chip_fryer`,     -- freidora de patatas de GTA V
    offset        = vec3(1.4, 0.0, 0.0),   -- posición por defecto de la freidora RELATIVA a la parrilla (x = derecha, y = delante)
    headingOffset = 0.0,                   -- giro extra por defecto respecto a la parrilla
    radius        = 0.8,                   -- radio de la zona de interacción (cuando no hay prop o el prop no carga)
    zoneZ         = 0.3,                   -- altura de esa zona si el prop no carga (apuntando al suelo)
    surfaceZ      = 0.9,                   -- altura de esa zona cuando el punto va SIN modelo 3D (para apuntar a tu freidora real)
    label         = 'Freír',
    icon          = 'fa-solid fa-fire-burner',
}

-- Escena 3D de la parrilla. Todas las posiciones son RELATIVAS a la parrilla (x = derecha, y = delante, z = arriba)
Config.Grill = {
    model  = `prop_bbq_5`,           -- prop de la parrilla
    top    = vec3(0.0, 0.0, 0.95),   -- superficie de la parrilla: altura sobre el suelo donde van las hamburguesas

    -- Interacción
    label  = 'Cocinar',
    icon   = 'fa-solid fa-fire-burner',
    radius = 1.2,

    -- Cámara
    camera = vec3(0.0, -0.6, 2.1),
    camFov = 55.0,

    -- Props
    burgerProp  = `prop_cs_burger_01`,
    spatulaProp = `prop_fish_slice_01`,
    spatulaOffset = vec3(0.0, -0.06, 0.03), -- ajusta si la espátula se ve descolocada
    spatulaRot    = vec3(0.0, 0.0, 0.0),    -- rotación extra de la espátula (x, y, z)
    burgerLift    = 0.02,                   -- cuánto se eleva la hamburguesa sobre la superficie

    -- Huecos de la parrilla (cada uno es una hamburguesa a la vez)
    slotOffsets = {
        vec3(-0.22, 0.0, 0.0),
        vec3( 0.00, 0.0, 0.0),
        vec3( 0.22, 0.0, 0.0),
    },

    -- Zonas laterales
    trayOffset  = vec3(-0.75, 0.0, 0.0), -- bandeja de hamburguesas (izquierda)
    plateOffset = vec3( 0.75, 0.0, 0.0), -- plato (derecha)

    -- Tamaños de interacción (en metros)
    burgerRadius = 0.06,  -- radio de la hamburguesa (define "agarrar por un lado")
    pickRadius   = 0.10,  -- a qué distancia del centro puedes agarrarla
    dropRadius   = 0.11,  -- a qué distancia de un hueco se suelta
    plateRadius  = 0.20,  -- radio de la zona del plato
}

-- Recetas
-- station:     'grill' (por defecto) o 'fryer'
-- ingredients: item = cantidad necesaria (para TODA la tanda)
-- result:      item que se obtiene (por cada hamburguesa bien hecha / por cada tanda de la freidora)
--
-- Solo parrilla:
--   burgers:  cuántas hamburguesas hay en la bandeja
--   sideTime: ms que tarda cada lado en pasar de crudo a quemado
--   flipFrom: % de cocción a partir del cual se le puede dar la vuelta / sacar
--
-- Solo freidora:
--   dipTime:  ms de la barra de "sumergiendo las patatas"
--   skill:    dificultades de las teclas de ox_lib ('easy', 'medium', 'hard'); una tecla por cada una
--   keys:     teclas que pueden salir (ox_lib elige una al azar en cada paso)
--   minTime:  segundos mínimos que debe durar (anti-trampas)
Config.Recipes = {
    hamburguesa = {
        station     = 'grill',
        label       = 'Hamburguesa',
        description = '2 x Teléfono + 1 x Radio  →  2 hamburguesas',
        icon        = 'burger',
        ingredients = {
            phone = 2,
            radio = 1,
        },
        burgers     = 2,
        result      = { item = 'burger', amount = 1 },
        sideTime    = 6000,
        flipFrom    = 55,
    },

    patatas = {
        station     = 'fryer',
        label       = 'Patatas fritas',
        description = '2 x Teléfono + 1 x Radio',
        icon        = 'fire-burner',
        ingredients = {
            phone = 2,
            radio = 1,
        },
        batch       = 1,
        result      = { item = 'burger', amount = 1 },
        dipTime     = 2500,
        skill       = { 'easy', 'medium', 'medium' },
        keys        = { 'w', 'a', 's', 'd' },
        minTime     = 2,
    },
}