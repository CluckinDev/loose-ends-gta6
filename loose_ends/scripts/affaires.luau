--!strict
-- Loose Ends : vos empreintes. Une seule chose en plus de ce que la police du jeu sait déjà retenir (visage, tenue, véhicule…).
--
-- * Vous touchez quelqu'un à mains nues (coups, prise, fouille, vêtements, corps porté) et il est mort, ou meurt ensuite :
--   vos empreintes sont sur lui. Une balle tirée de loin n'en laisse pas ; des gants non plus.
-- * Quelqu'un trouve le corps (jauge du jeu, puis 12 s pour l'en empêcher) : la police a vos empreintes. Changer de tenue ou de
--   voiture n'y fait rien. Elle sait qui vous êtes dès qu'elle a quelque chose contre vous, et un policier peut vous reconnaître.
-- * Sans vos empreintes : l'eau profonde, le feu, les bêtes sauvages. Le coffre d'une voiture fait gagner du temps.
-- * Un rival de Rivals tué sans témoin des siens : sa bande ne l'apprend que si on trouve le corps.
-- * L'icône rouge est celle du jeu : on lui dit que votre identité est connue, il fait le reste.
--
-- Script VISE (Luau). GPL-3.0-or-later.

local WorldNav = require("world_nav")
local NpcDirector = require("npc_director")
local ok_tenue, Tenue = pcall(require, "infiltration_tenue") -- celle d'Undercover : dit si vous portez des gants

local function log(m: string)
    vise.log(string.sub("affaires: " .. m, 1, 320))
end
if not vise.native.available() then
    log("pas de jeu ici : rien à faire")
    return
end
if not ok_tenue then
    Tenue = nil
    log("Undercover absent : les gants ne comptent pas")
end

-- Réglages ------------------------------------------------------------------------------------------
local PAS = 0.25 -- s entre deux regards
local MAX_CORPS = 4 -- au-delà, on ne suit que les premiers
local CONTACT = 2.0 -- m
local VUE_CORPS, VUE_VOUS = 20.0, 14.0 -- m
local ANGLE = 65.0 -- degrés de chaque côté du regard
local DOUTE_PRES, DOUTE_LOIN, DOUTE_BAISSE = 0.45, 0.12, 0.10 -- certitude par seconde (1 : il a compris)
local APPEL = 12.0 -- s : le temps qu'il appelle
local LOIN = 150.0 -- m : vous êtes parti
local OUBLI = { foule = { 60, 150 }, quelques = { 180, 420 }, desert = { 700, 1300 }, voiture = { 900, 1500 }, betes = { 60, 120 } } -- s, sans vous
local DOSSIER = 2880.0 -- s : la police garde vos empreintes un jour de jeu
local RECONNU_PRES, RECONNU_LOIN, RECONNU_BAISSE = 0.20, 0.05, 0.12 -- un policier qui vous dévisage
local ETOILES = 2 -- la police a vos empreintes
local PROFOND = 2.0 -- m d'eau
local EAU_S, EAU_INCONNUE_S, FEU_S = 6.0, 20.0, 5.0
local BETE_VUE, BETE_PRES, BETE_S = 30.0, 4.0, 15.0 -- une bête sent le corps ; à portée de gueule ; le temps qu'il faut
local GANTS = 0xEABE0032 -- catégorie de vêtement du jeu
local FACTIONS = { 0x11CA4541, 0x3F0DC507, 0x639CCD75 } -- « law » (toute la police), puis ses postes et ses fourrières
local AUCUN = string.rep("\0", 16)

-- Outils --------------------------------------------------------------------------------------------
local function appel(nom: string, sig: string, ...: any): (boolean, ...any)
    return pcall(vise.native.call, nom, sig, ...)
end
local function vrai(nom: string, sig: string, ...: any): boolean
    local ok, r = appel(nom, sig, ...)
    return ok and r == true
end
local function nombre(nom: string, sig: string, ...: any): number
    local ok, r = appel(nom, sig, ...)
    return if ok and type(r) == "number" then r else 0
end
local function joueur(): string?
    local ok, ped = appel("PLAYER::PLAYER_PED_ID", "->h")
    return if ok and type(ped) == "string" and ped ~= AUCUN then ped else nil
end
local function existe(h: string?): boolean
    return h ~= nil and h ~= AUCUN and vrai("ENTITY::DOES_ENTITY_EXIST", "h->b", h)
end
local function position(e: string): (number?, number, number)
    local ok, x, y, z = appel("ENTITY::GET_ENTITY_COORDS", "h,b->v3", e, true)
    if ok and type(x) == "number" and type(y) == "number" and type(z) == "number" then
        return x, y, z
    end
    return nil, 0, 0
end
-- En jeu, l'icône suffit : seules les actions d'essai du menu affichent un message.
local function notifier(texte: string, essai: boolean?)
    log("message : " .. texte)
    if essai ~= true then
        return
    end
    pcall((vise :: any).gameui.notice, "tip", texte, "", nil, 6)
end
local function en_mission(): boolean
    local f = (vise :: any).gameui.mission_flag
    if type(f) ~= "function" then
        return false
    end
    local ok, v = pcall(f)
    return ok and v == true
end
local function etoiles(ped: string): number
    return nombre("PLAYER::GET_PLAYER_WANTED_LEVEL", "h->i32", ped)
end
local corps_essai: { [string]: number } = {} -- corps du menu d'essai -> s écoulées depuis leur création
-- Le jeu ne dit pas toujours « mort » un personnage qui n'a plus de vie (vu dans Rivals).
local function mort(p: string): boolean
    if corps_essai[p] ~= nil or vrai("ENTITY::IS_ENTITY_DEAD", "h->b", p) then
        return true
    end
    local ok, n = appel("ENTITY::GET_ENTITY_HEALTH", "h->i32", p)
    return ok and type(n) == "number" and n <= 0 and vrai("PED::IS_PED_HUMAN", "h->b", p)
end
local function hasard(l: { number }): number
    return l[1] + math.random() * (l[2] - l[1])
end
local function hexa(h: string): string
    return (string.gsub(h, ".", function(c)
        return string.format("%02x", string.byte(c))
    end))
end
-- Une native du jeu remplit une adresse : nombre à +8, taille à +0x10, poignées à +0x28.
local function liste(nom: string, sig: string, ped: string, ...: any): { string }
    local res: { string } = {}
    local sortie = buffer.create(64)
    if not appel(nom, sig, ped, sortie, ...) then
        return res
    end
    local a = buffer.readu32(sortie, 0) + buffer.readu32(sortie, 4) * 4294967296
    local tete = if a > 0x10000 and a < 0x7FFFFFFFF000 then vise.memory.read(a, 0x28) else nil
    if tete == nil or buffer.len(tete) < 0x28 or buffer.readu32(tete, 0x10) ~= 16 then
        return res
    end
    local n = math.min(buffer.readu32(tete, 8), 64)
    local l = if n > 0 then vise.memory.read(a + 0x28, n * 16) else nil
    if l == nil or buffer.len(l) < n * 16 then
        return res
    end
    for i = 0, n - 1 do
        local h = buffer.readstring(l, i * 16, 16)
        if h ~= AUCUN and h ~= ped then
            table.insert(res, h)
        end
    end
    return res
end
local function a_terre(p: string): boolean
    return mort(p) or vrai("PED::IS_PED_INCAPACITATED", "h->b", p) or vrai("PED::_IN_DOWNED_MOTION_STATE", "h->b", p)
end
local function policier(p: string): boolean
    return vrai("PED::_IS_PED_A_COP", "h->b", p)
end
-- p voit-il cette personne ? (distance, regard, puis obstacle)
local function voit(p: string, but: string, portee: number): (boolean, number)
    local px, py, pz = position(p)
    local x, y, z = position(but)
    if px == nil or x == nil then
        return false, 999
    end
    local dx, dy = x - px, y - py
    local plat = math.sqrt(dx * dx + dy * dy)
    if plat > portee or math.abs(z - pz) > 4 then
        return false, plat
    end
    local cap = nombre("ENTITY::GET_ENTITY_HEADING", "h->f32", p) -- radians
    if plat > 2 and (-math.sin(cap) * dx + math.cos(cap) * dy) / plat < math.cos(math.rad(ANGLE)) then
        return false, plat
    end
    return vrai("ENTITY::HAS_ENTITY_CLEAR_LOS_TO_ENTITY", "h,h,b,b->b", p, but, true, true), plat
end
-- Qui appellerait la police : un passant à pied, qui n'est ni avec vous ni en train de se battre.
local function peut_parler(p: string, ped: string): boolean
    if vrai("PED::IS_PED_IN_ANY_VEHICLE", "h,b,b,b->b", p, false, false, false) or vrai("PED::IS_PED_IN_COMBAT", "h,h->b", p, ped) then
        return false
    end
    local ok, r = appel("PED::GET_RELATIONSHIP_BETWEEN_PEDS", "h,h->i32", p, ped)
    return not (ok and type(r) == "number" and r >= 0 and r <= 1) -- 0 compagnon, 1 respect
end
local function vitesse(pres: number, loin: number, d: number, portee: number): number
    return pres + (loin - pres) * math.clamp((d - 3) / (portee - 3), 0, 1)
end

local function voiture_de(): string? -- celle où vous êtes, sinon la dernière
    local ok, v = appel("PLAYER::GET_PLAYERS_LAST_VEHICLE", "->h")
    return if ok and type(v) == "string" and existe(v) then v else nil
end
local function qui(): string
    local ok, i = appel("PLAYER::GET_PLAYER_INDEX", "->i32")
    return string.format("%08X", if ok then bit32.band(nombre("PLAYER::_GET_PLAYER_CHARACTER_HASH", "i32->u32", i), 0xFFFFFFFF) else 0)
end
local function entre(a: string, b: string): number
    local x, y, z = position(a)
    local bx, by, bz = position(b)
    return if x ~= nil and bx ~= nil then math.sqrt((x - bx) ^ 2 + (y - by) ^ 2 + (z - bz) ^ 2) else 999
end
local gants_t, gants_mis = -99.0, false
local function gants(ped: string, t: number): boolean
    if Tenue ~= nil and t - gants_t > 2 then
        gants_t = t
        local ok, l = pcall(Tenue.lire, ped)
        if ok and l ~= nil then
            gants_mis = false
            for _, p in l do
                gants_mis = gants_mis or p.cat == GANTS
            end
        end
    end
    if vise.exports.has("gants.actifs") then -- le bandeau du jeu vaut gants (gants.luau)
        local ok, oui = pcall(vise.exports.call, "gants.actifs")
        return gants_mis or (ok and oui == true)
    end
    return gants_mis
end

-- État ----------------------------------------------------------------------------------------------
type Corps = {
    h: string, x: number, y: number, z: number,
    etat: "libre" | "porte" | "coffre", v: string?, candidate: string?, candidate_t: number,
    eau: number, surface: number?, feu: number, gens: number, bete: number, betes: boolean, appat: number,
    doutes: { [string]: number }, appelant: string?, appel_t: number, marque: number?,
    loin: number?, perdu: number, -- s avant qu'on le trouve sans vous
    empreintes: { [string]: boolean }, rival: string?, rival_nom: string?,
}
local corps: { Corps } = {}
local dossiers: { [string]: number } = {} -- personnage -> jusqu'à quand la police a ses empreintes
local touches: { [string]: { [string]: boolean } } = {} -- personne -> qui l'a touchée à mains nues
local n_touches = 0
local T, garde_t = 0.0, 0.0
local reconnus: { [string]: number } = {}
local d_essai: { [string]: boolean } = {} -- empreintes venues du menu d'essai : jamais gardées
local partie: number? = nil -- numéro de la partie chargée, donné par VISE
-- Gardé dans la sauvegarde elle-même (« personnage=secondes restantes ; … ») : une autre partie n'en sait rien.
local function sauver()
    garde_t = 0
    if partie == nil then
        return
    end
    local t: { string } = {}
    for k, fin in dossiers do
        if not d_essai[k] and fin > T then
            table.insert(t, string.format("%s=%d", k, math.ceil(fin - T)))
        end
    end
    local ok, fait, raison = pcall((vise :: any).gameui.save_set, "loose_ends", partie, table.concat(t, ";"))
    if not (ok and fait == true) then
        log("empreintes pas gardées : " .. tostring(if ok then raison else fait))
    end
end
-- Vrai quand une autre partie vient d'être chargée.
local function suivre_partie(): boolean
    local ok, n, contenu, raison = pcall((vise :: any).gameui.save_get, "loose_ends")
    if not ok or type(n) ~= "number" or n == partie or raison == "not_read" then
        return false
    end
    partie = n
    table.clear(dossiers)
    table.clear(d_essai)
    for k, v in string.gmatch(if type(contenu) == "string" then contenu else "", "(%x+)=(%d+)") do
        dossiers[k] = T + math.min(tonumber(v) :: number, DOSSIER)
    end
    log("partie chargée" .. (if next(dossiers) ~= nil then " : la police a déjà des empreintes" else ", police sans empreintes"))
    return true
end

local function demarquer(c: Corps)
    if c.marque ~= nil then
        pcall(WorldNav.remove_blip, c.marque)
        c.marque = nil
    end
end
local function lacher(c: Corps)
    demarquer(c)
    if existe(c.h) then
        local b = buffer.create(16)
        buffer.writestring(b, 0, c.h, 16)
        appel("ENTITY::SET_ENTITY_AS_NO_LONGER_NEEDED", "buf->", b)
    end
    local i = table.find(corps, c)
    if i ~= nil then
        table.remove(corps, i)
    end
end

local function efface(c: Corps, texte: string)
    notifier(if c.rival_nom ~= nil then texte .. " " .. c.rival_nom .. "'s crew will never know." else texte)
    lacher(c)
end
local a_lancer: { [string]: boolean } = {} -- personnages que la police doit se mettre à chercher
local function trouve(c: Corps, comment: string)
    local miennes = false
    for _, q in table.clone(corps) do -- et ceux d'à côté : c'est la même histoire
        if q == c or (q.etat == "libre" and (q.x - c.x) ^ 2 + (q.y - c.y) ^ 2 < 900) then
            for k in q.empreintes do
                d_essai[k] = if (comment == "essai" or corps_essai[q.h] ~= nil) and (dossiers[k] == nil or d_essai[k]) then true else nil
                dossiers[k], a_lancer[k], miennes = T + DOSSIER, true, true
            end
            if q.rival ~= nil then
                local ok, r = pcall(vise.exports.call, "rivals.corps_trouve", q.rival, q.rival_nom or "")
                log("rival trouvé : " .. tostring(ok and r))
            end
            lacher(q)
        end
    end
    log(string.format("corps trouvé (%s), empreintes : %s", comment, tostring(miennes)))
    if miennes then
        notifier("The body was found. The police have your fingerprints.")
        sauver()
    end
end
local function du_corps(h: string): Corps?
    for _, c in corps do
        if c.h == h then
            return c
        end
    end
    return nil
end
local function suivre(h: string): Corps?
    local deja = du_corps(h)
    if deja ~= nil then
        return deja
    end
    local x, y, z = position(h)
    if #corps >= MAX_CORPS or x == nil then
        return nil
    end
    local c: Corps = { h = h, x = x, y = y, z = z, etat = "libre", v = nil, candidate = nil, candidate_t = 0, eau = 0, surface = nil, feu = 0,
        gens = 0, bete = 0, betes = false, appat = 99, doutes = {}, appelant = nil, appel_t = 0, marque = nil, loin = nil, perdu = 0,
        empreintes = {}, rival = nil, rival_nom = nil }
    appel("ENTITY::SET_ENTITY_AS_MISSION_ENTITY", "h,b,b->", h, true, true) -- sinon le jeu l'enlève
    table.insert(corps, c)
    log(string.format("corps suivi, %d en tout", #corps))
    return c
end

-- Empreintes ----------------------------------------------------------------------------------------
local oublies: { [string]: boolean } = {} -- morts dont l'affaire est réglée
local function toucher(ped: string, h: string, comment: string)
    if gants(ped, T) then
        return
    end
    local moi = qui()
    local l = touches[h]
    if l == nil then
        if n_touches > 200 then
            table.clear(touches)
            table.clear(oublies)
            n_touches = 0
        end
        l = {}
        touches[h] = l
        n_touches += 1
    end
    if not l[moi] then
        l[moi] = true
        log("empreintes laissées : " .. comment)
    end
end
local fouilles: { [string]: boolean } = {}
local function contacts(ped: string, voisins: { string })
    local melee = vrai("PED::IS_PED_IN_MELEE_COMBAT", "h->b", ped)
    for _, h in voisins do
        if touches[h] == nil or not touches[h][qui()] then
            if entre(h, ped) < CONTACT and vrai("PED::IS_PED_HUMAN", "h->b", h) then
                if melee and vrai("ENTITY::HAS_ENTITY_BEEN_DAMAGED_BY_ENTITY", "h,h,b,b->b", h, ped, true, true) then
                    toucher(ped, h, "coups")
                elseif vrai("ENTITY::_GET_IS_PICKED_UP", "h->b", h) then
                    toucher(ped, h, "porté")
                elseif mort(h) then
                    local vide = vrai("ENTITY::_IS_ENTITY_FULLY_LOOTED", "h,b->b", h, true)
                    if vide and fouilles[h] == false then
                        toucher(ped, h, "fouille")
                    end
                    fouilles[h] = vide
                end
            else
                fouilles[h] = nil
            end
        end
        local l = touches[h]
        if l ~= nil and not oublies[h] and mort(h) then
            local neuf = du_corps(h) == nil
            local c = suivre(h)
            if c ~= nil then
                oublies[h] = true
                c.empreintes = l
                if neuf then
                    notifier("Your fingerprints are on the body. Do not let anyone find it.")
                end
            end
        end
    end
end

-- Où est le corps ? ---------------------------------------------------------------------------------
local function attache(h: string, v: string): boolean
    return vrai("ENTITY::IS_ENTITY_ATTACHED_TO_ENTITY", "h,h->b", h, v)
end
local function voiture_proche(ped: string, c: Corps, portee: number): string?
    local l = liste("PED::GET_PED_NEARBY_VEHICLES", "h,buf->", ped)
    local derniere = voiture_de()
    if derniere ~= nil then
        table.insert(l, 1, derniere)
    end
    local choix: string? = nil
    local dmin = portee
    for _, v in l do
        if existe(v) then
            if existe(c.h) and attache(c.h, v) then
                return v
            end
            local x, y, z = position(v)
            local d = if x ~= nil then math.sqrt((x - c.x) ^ 2 + (y - c.y) ^ 2 + (z - c.z) ^ 2) else 999
            if d < dmin then
                choix, dmin = v, d
            end
        end
    end
    return choix
end
local function dans_coffre(c: Corps, v: string, comment: string)
    c.etat, c.v, c.candidate = "coffre", v, nil
    log("corps dans un coffre (" .. comment .. ")")
end
local function situer(ped: string, c: Corps, dt: number)
    local la = existe(c.h)
    if la then
        local x, y, z = position(c.h)
        if x ~= nil and x ~= 0 then
            c.x, c.y, c.z = x, y, z
        end
    end
    local porte = la and vrai("ENTITY::_GET_IS_PICKED_UP", "h->b", c.h)
    if porte then
        if c.etat ~= "porte" then
            log("corps porté" .. (if c.etat == "coffre" then ", sorti du coffre" else ""))
        end
        c.etat, c.v, c.candidate, c.surface, c.eau, c.loin = "porte", nil, nil, nil, 0, nil
        return
    end
    if c.etat == "porte" then
        local v = voiture_proche(ped, c, 5.0)
        c.etat = "libre"
        local lie = la and v ~= nil and attache(c.h, v)
        log(string.format("corps lâché : présent %s, visible %s, voiture %s, attaché %s", tostring(la),
            tostring(la and vrai("ENTITY::IS_ENTITY_VISIBLE", "h->b", c.h)), tostring(v ~= nil), tostring(lie)))
        if v ~= nil then
            if lie then
                dans_coffre(c, v, "attaché")
            elseif not la then
                dans_coffre(c, v, "le jeu l'a rangé")
            else
                c.candidate, c.candidate_t = v, 0
            end
        end
    end
    -- Le rangement prend un moment, et le jeu peut garder le corps à part : la voiture qui l'emmène fait foi.
    local v = c.candidate
    if c.etat == "libre" and v ~= nil then
        c.candidate_t += dt
        if not existe(v) then
            c.candidate = nil
        elseif not la then
            dans_coffre(c, v, "le jeu l'a rangé")
        elseif attache(c.h, v) then
            dans_coffre(c, v, "attaché")
        else
            local vx, vy, vz = position(v)
            local d = if vx ~= nil then math.sqrt((vx - c.x) ^ 2 + (vy - c.y) ^ 2 + (vz - c.z) ^ 2) else 999
            if d > 6 then
                c.candidate = nil
            elseif d < 4 and nombre("ENTITY::GET_ENTITY_SPEED", "h->f32", v) > 5 then
                dans_coffre(c, v, "il roule avec elle")
            end
        end
    end
    if c.etat == "coffre" then
        local cv = c.v :: string
        if existe(cv) then
            local x, y, z = position(cv)
            if x ~= nil then
                if la and not attache(c.h, cv) and (x - c.x) ^ 2 + (y - c.y) ^ 2 + (z - c.z) ^ 2 > 36 then
                    c.etat, c.v = "libre", nil
                    log("corps tombé du coffre")
                else
                    c.x, c.y, c.z = x, y, z
                end
            end
        end
    end
end

-- Eau profonde et feu : rend vrai si l'affaire est effacée.
local function fond(c: Corps): number?
    local b, n = buffer.create(16), buffer.create(32)
    local ok, r = appel("MISC::GET_GROUND_Z_AND_NORMAL_FOR_3D_COORD", "v3,buf,buf->b", c.x, c.y, c.z + 0.5, b, n)
    return if ok and r == true then buffer.readf32(b, 0) else nil
end
local function disparu(c: Corps, dt: number): boolean
    if c.etat == "porte" then
        return false
    end
    local e = if c.etat == "coffre" then c.v else c.h
    if e == nil or not existe(e) then
        if c.eau > 0 and c.etat == "libre" then
            efface(c, "The water took the body. Your prints went with it.") -- le jeu l'a enlevé pendant qu'il coulait
            return true
        end
        return false
    end
    if vrai("ENTITY::IS_ENTITY_IN_WATER", "h->b", e) then
        c.surface = c.surface or c.z
        c.eau += dt
        if c.eau >= EAU_S then
            local sol = fond(c)
            if (sol ~= nil and (c.surface :: number) - sol >= PROFOND) or (sol == nil and c.eau >= EAU_INCONNUE_S) then
                efface(c, if c.etat == "coffre" then "The car went down with the body. Your prints went with it." else "The water took the body. Your prints went with it.")
                return true
            end
        end
    else
        c.eau, c.surface = 0, nil
    end
    local feux = nombre("FIRE::GET_NUMBER_OF_FIRES_IN_RANGE", "v3,f32->i32", c.x, c.y, c.z, if c.etat == "coffre" then 2.5 else 1.2)
    if c.etat == "coffre" and mort(e) then
        efface(c, "The car burned with the body. Your prints went with it.")
        return true
    end
    c.feu = if feux > 0 then c.feu + dt else 0
    if c.etat == "libre" and c.feu >= FEU_S then
        efface(c, "The fire took care of the body, and your prints.")
        return true
    end
    return false
end

-- Les bêtes du jeu ignorent les morts : on les envoie vers le corps (tâche du jeu), et on compte le temps qu'elles y passent.
local function betes(c: Corps, voisins: { string }, dt: number): boolean
    c.betes = false
    if c.etat ~= "libre" or not existe(c.h) then
        return false
    end
    local la, choix, dmin = false, nil :: string?, BETE_VUE
    for _, p in voisins do
        if p ~= c.h and existe(p) and vrai("ENTITY::GET_IS_PREDATOR", "h->b", p) and not mort(p) then
            local d = entre(p, c.h)
            la = la or d < BETE_PRES
            if d < dmin then
                choix, dmin = p, d
            end
        end
    end
    c.betes = choix ~= nil
    c.appat += dt
    if choix ~= nil and dmin >= BETE_PRES and c.appat > 10 then
        c.appat = 0
        appel("TASK::TASK_GO_TO_ENTITY", "h,h,i32,f32,f32->", choix, c.h, -1, 1.0, 1.5)
        log(string.format("une bête à %.0f m est attirée par le corps", dmin))
    end
    if la then
        c.bete += dt
    end
    if c.bete < BETE_S or vrai("CAMERA::IS_SPHERE_VISIBLE", "v3,f32->b", c.x, c.y, c.z, 1.5) then
        return false -- on ne le voit pas s'évaporer
    end
    local h = c.h
    efface(c, "The animals got to the body. Nothing left of your prints.")
    appel("ENTITY::DELETE_ENTITY", "buf->", buffer.fromstring(h))
    return true
end

-- Découverte ----------------------------------------------------------------------------------------
local CHOC_H, CHOC_F = vise.joaat("gameplay@gestures@amb@male@neutral@reacts@shocked_high"), vise.joaat("gameplay@gestures@amb@female@neutral@reacts@shocked_high")
local CHOC = vise.joaat("high_var_01")
local function sursaut(p: string, but: string)
    appel("TASK::TASK_TURN_PED_TO_FACE_ENTITY", "h,h,i32,f32,f32,f32->", p, but, math.floor(APPEL * 1000), 0.0, 0.0, 0.0)
    local dico = if vrai("PED::IS_PED_MALE", "h->b", p) then CHOC_H else CHOC_F
    if not vrai("STREAMING::HAS_ANIM_DICT_LOADED", "u32->b", dico) then
        appel("STREAMING::REQUEST_ANIM_DICT", "u32->", dico)
        return
    end
    local b = buffer.create(0x90)
    buffer.writeu32(b, 0x08, dico)
    buffer.writeu32(b, 0x0C, CHOC)
    buffer.writef32(b, 0x14, 1.0)
    buffer.writef32(b, 0x18, 1.0)
    buffer.writef32(b, 0x20, 0.25)
    buffer.writef32(b, 0x24, 0.25)
    buffer.writei32(b, 0x28, -1)
    buffer.writeu32(b, 0x38, 32)
    buffer.writeu32(b, 0x40, 1)
    buffer.writef32(b, 0x50, -1.0)
    appel("TASK::PLAY_ENTITY_SCRIPTED_ANIM", "h,buf->", p, b)
end

local function suivre_appel(c: Corps, dt: number)
    local a = c.appelant
    if a == nil then
        return
    end
    c.appel_t += dt
    if not existe(a) or a_terre(a) then
        log("l'appel n'aboutit pas : le témoin est à terre ou parti")
        c.appelant = nil
        demarquer(c)
    elseif c.appel_t >= APPEL then
        c.appelant = nil
        demarquer(c)
        trouve(c, "signalé par un passant")
    end
end

local function regards(ped: string, c: Corps, voisins: { string }, dt: number, jauges: { [string]: number })
    if c.etat ~= "libre" or not existe(c.h) then
        table.clear(c.doutes)
        c.gens = 0
        return
    end
    local signale = false -- un corps voisin l'est déjà : c'est la même histoire
    for _, q in corps do
        signale = signale or (q ~= c and (q.appelant ~= nil) and (q.x - c.x) ^ 2 + (q.y - c.y) ^ 2 < 900)
    end
    local gens = 0
    local suite: { [string]: number } = {}
    for _, p in voisins do
        if p ~= c.h and existe(p) and vrai("PED::IS_PED_HUMAN", "h->b", p) and not a_terre(p) then
            gens += 1
            local flic = policier(p)
            -- Déjà signalé : seuls les policiers comptent encore.
            if flic or (not signale and c.appelant == nil and peut_parler(p, ped)) then
                local oui, d = voit(p, c.h, VUE_CORPS)
                local n = c.doutes[p] or 0
                n += if oui then vitesse(DOUTE_PRES, DOUTE_LOIN, d, VUE_CORPS) * dt else -DOUTE_BAISSE * dt
                if n >= 1 then
                    if flic then
                        trouve(c, "vu par un policier")
                        return
                    end
                    c.appelant, c.appel_t = p, 0
                    sursaut(p, c.h)
                    local ok, id = pcall(WorldNav.add_entity_blip, p, { style = vise.joaat("BLIP_STYLE_ENEMY") })
                    c.marque = if ok and type(id) == "number" then id else nil
                    log("un passant a trouvé le corps, il appelle")
                    notifier("A passerby found the body and is calling the police.")
                    table.clear(c.doutes)
                    c.gens = gens
                    return
                elseif n > 0 then
                    suite[p] = n
                    jauges[p] = math.max(jauges[p] or 0, n)
                end
            end
        end
    end
    c.doutes, c.gens = suite, gens
end

-- Dossier -------------------------------------------------------------------------------------------
-- La police a quelque chose contre vous et vos empreintes : le jeu apprend votre identité (son icône, ses règles).
local identifie, essais_id, id_t = false, 0, 0.0
local VUE_TENUE = 60.0 -- m : au-delà, un policier ne détaille pas vos vêtements
local propre, tenue_lue = false, 0 -- propre : recherché par vos seules empreintes, aucun policier ne vous a vu depuis
local TOUTES = { 0x11CA4541, 0x3F0DC507, 0x639CCD75, 0xAB010038, 0x85807E3D } -- et les deux autres vues dans les fiches du jeu
local function absoudre(ped: string) -- la police oublie identité et tenue
    for _, f in TOUTES do
        appel("LAW::_ABSOLVE_PED_RECOGNITION", "h,u32,h->", ped, f, AUCUN)
    end
end
local function etat_identite(ped: string): (number, number)
    return nombre("LAW::_GET_RECOGNITION_STATE_FOR_PED_IDENTITY", "h,u32,b,b,b->i32", ped, 0, true, true, true),
        nombre("LAW::_GET_RECOGNITION_STATE_FOR_PED_APPEARANCE", "h,u32,b,b,b->i32", ped, 0, true, true, true)
end
local function identifier(ped: string, dt: number)
    id_t += dt
    if identifie or essais_id >= 12 or id_t < 1 then
        return
    end
    id_t = 0
    essais_id += 1
    local avant, avant_a = etat_identite(ped)
    local oublier = propre and avant_a == 3 -- des empreintes ne disent rien de vos vêtements : une vieille tenue notée s'efface
    if oublier then
        absoudre(ped)
    end
    if avant ~= 3 or oublier then
        -- Entre les deux signaux, le module natif ne laisse noter que l'identité, pas les vêtements (src/loose_ends.c).
        appel("LAW::_SET_RECOGNITION_FOR_PED", "h,u32,h,b,b->", ped, 0x1D5E0001, AUCUN, true, false)
        for _, f in FACTIONS do
            appel("LAW::_SET_RECOGNITION_FOR_PED", "h,u32,h,b,b->", ped, f, AUCUN, true, false)
        end
        appel("LAW::_SET_RECOGNITION_FOR_PED", "h,u32,h,b,b->", ped, 0x1D5E0000, AUCUN, true, false)
    end
    local apres, apres_a = etat_identite(ped)
    if essais_id == 1 or apres ~= avant or essais_id == 12 then
        log(string.format("identité transmise au jeu, essai %d : identité %d -> %d, apparence %d -> %d, vu par un policier : %s", essais_id, avant, apres, avant_a, apres_a, tostring(not propre)))
    end
    tenue_lue = apres_a
    if apres == 3 then
        identifie = true
        if avant ~= 3 then
            notifier("The police matched your fingerprints. They know who you are.")
        end
    end
end
local recherche_avant = false
local function suivre_dossier(ped: string, voisins: { string }, dt: number, recherche: boolean, jauges: { [string]: number })
    local moi = qui()
    for k, fin in dossiers do
        if T >= fin then
            dossiers[k] = nil
            log("empreintes périmées")
            sauver()
        end
    end
    if dossiers[moi] ~= nil and a_lancer[moi] then -- voulu : vos empreintes, donc deux étoiles
        a_lancer[moi] = nil
        if etoiles(ped) < ETOILES then
            propre = etoiles(ped) == 0
            id_t = 1 -- sans attendre : l'identité seule, avant qu'on vous voie
            appel("PLAYER::SET_PLAYER_WANTED_LEVEL", "h,i32->", ped, ETOILES)
            log("empreintes connues : recherché, étoiles lues ensuite " .. etoiles(ped))
        end
        recherche = true
    end
    if recherche_avant and not recherche then
        if identifie and dossiers[moi] ~= nil then
            dossiers[moi] = nil -- l'affaire est celle du jeu, maintenant
            log("dossier passé au jeu")
            sauver()
        end
        identifie, essais_id, propre = false, 0, false
    end
    recherche_avant = recherche
    if dossiers[moi] == nil then
        table.clear(reconnus)
        return
    end
    if recherche then
        table.clear(reconnus)
        if propre then
            for _, p in voisins do
                if existe(p) and policier(p) and not a_terre(p) and (voit(p, ped, VUE_TENUE)) then
                    propre = false
                    log("un policier vous voit : la tenue peut être notée")
                    break
                end
            end
        end
        identifier(ped, dt)
        if identifie then
            local _, a = etat_identite(ped)
            if a ~= tenue_lue then
                log(string.format("tenue : apparence %d -> %d, vu par un policier : %s", tenue_lue, a, tostring(not propre)))
                tenue_lue = a
            end
        end
        return
    end
    local ok, role = pcall(vise.exports.call, "infiltration.role")
    if ok and role ~= nil then -- sous l'uniforme d'un autre
        table.clear(reconnus)
        return
    end
    local suite: { [string]: number } = {}
    for _, p in voisins do
        if existe(p) and policier(p) and not a_terre(p) then
            local oui, d = voit(p, ped, VUE_VOUS)
            local n = (reconnus[p] or 0) + (if oui then vitesse(RECONNU_PRES, RECONNU_LOIN, d, VUE_VOUS) * dt else -RECONNU_BAISSE * dt)
            if n >= 1 then
                log("reconnu par un policier")
                notifier("An officer recognized you. The police still have your fingerprints.")
                appel("PLAYER::SET_PLAYER_WANTED_LEVEL", "h,i32->", ped, ETOILES)
                table.clear(reconnus)
                return
            elseif n > 0 then
                suite[p] = n
                jauges[p] = math.max(jauges[p] or 0, n)
            end
        end
    end
    reconnus = suite
end

-- La jauge de vigilance du jeu appartient à Undercover : on lui passe nos valeurs (texte : poignée, puis 0 à 100).
local montre = false
local function montrer(jauges: { [string]: number })
    local t: { string } = {}
    for h, n in jauges do
        if n > 0.04 and #t < 8 then
            table.insert(t, hexa(h) .. string.format("%02x", math.floor(math.clamp(n, 0, 1) * 100 + 0.5)))
        end
    end
    if #t > 0 or montre then
        montre = #t > 0
        pcall(vise.exports.call, "infiltration.montrer", "corps", table.concat(t))
    end
end

-- Échanges avec les autres mods ------------------------------------------------------------------------
-- Undercover et Pickpocket : vous venez de toucher cette personne.
vise.exports.provide("affaires.touche", function(h: string): boolean
    local ped = joueur()
    if ped == nil or type(h) ~= "string" or #h ~= 16 or en_mission() then
        return false
    end
    toucher(ped, h, "vêtements ou poches")
    return true
end)
-- Rivals : ce rival est mort sans témoin des siens. Vrai si on suit son corps : sa bande ne l'apprendra que si on le trouve.
vise.exports.provide("affaires.rival", function(h: string, m: string, nom: string): boolean
    local ped = joueur()
    if ped == nil or type(h) ~= "string" or #h ~= 16 or en_mission() or etoiles(ped) > 0 or not existe(h) or entre(ped, h) > 60 then
        return false
    end
    local c = suivre(h)
    if c == nil then
        return false
    end
    c.rival, c.rival_nom = m, nom
    log("c'est un rival : " .. nom)
    return true
end)

-- Essais (menu de VISE)
local troupe = NpcDirector.Director.new({ default_cleanup_mode = "release" })
vise.exports.provide("affaires.essai_corps", function(): boolean
    local ped = joueur()
    if ped == nil or #corps >= MAX_CORPS then
        return false
    end
    local x, y, z = position(ped)
    local ok, _, _, rz = appel("CAMERA::GET_GAMEPLAY_CAM_ROT", "i32->v3", 2)
    if x == nil or not ok or type(rz) ~= "number" then
        return false
    end
    if math.abs(rz) > 6.4 then
        rz = math.rad(rz)
    end
    troupe:spawn_async({ model = "0x1DAA0FB76A94FC2C", x = x - math.sin(rz) * 3, y = y + math.cos(rz) * 3, z = z, heading = 0,
        snap_ground = true, mission_entity = true, behavior = "none" }, function(p: string?, err: string?)
        if p == nil then
            log("essai : personne (" .. tostring(err) .. ")")
            return
        end
        pcall(troupe.untrack, troupe, p) -- le corps est suivi par ce mod, plus par la troupe
        appel("ENTITY::SET_ENTITY_HEALTH", "h,i32,h,b,b->", p, 0, AUCUN, false, false)
        appel("TASK::TASK_KNOCKED_OUT", "h,i32,b->", p, 600000, false) -- au sol même si le jeu ne le dit pas mort
        corps_essai[p] = 0
        toucher(ped, p, "essai")
        local c = suivre(p)
        if c ~= nil and touches[p] ~= nil then
            oublies[p] = true
            c.empreintes = touches[p]
            notifier("Test: your fingerprints are on the body.", true)
        end
        log("essai : corps créé" .. (if gants(ped, T) then ", mais vous portez des gants" else ""))
    end)
    return true
end)
vise.exports.provide("affaires.essai_trouve", function(): boolean
    local c = corps[#corps] -- le dernier
    if c == nil then
        return false
    end
    trouve(c, "essai")
    return true
end)
-- Une personne debout devant vous, à cette distance, tournée vers `but`. Rendue au jeu au bout de deux minutes.
local figurants: { { p: string, t: number } } = {}
local function figurant(ped: string, modele: string, d: number, but: string?, nom: string): boolean
    local x, y, z = position(ped)
    local ok, _, _, rz = appel("CAMERA::GET_GAMEPLAY_CAM_ROT", "i32->v3", 2)
    if #figurants >= 4 or x == nil or not ok or type(rz) ~= "number" then
        return false
    end
    if math.abs(rz) > 6.4 then
        rz = math.rad(rz)
    end
    troupe:spawn_async({ model = modele, x = x - math.sin(rz) * d, y = y + math.cos(rz) * d, z = z, heading = 0,
        snap_ground = true, mission_entity = true, behavior = "none" }, function(p: string?, err: string?)
        if p == nil then
            log("essai : " .. nom .. " pas apparu (" .. tostring(err) .. ")")
            return
        end
        table.insert(figurants, { p = p, t = 120 })
        local vers = if existe(but) then but :: string else ped
        appel("TASK::TASK_TURN_PED_TO_FACE_ENTITY", "h,h,i32,f32,f32,f32->", p, vers, 60000, 0.0, 0.0, 0.0)
        log(string.format("essai : %s apparu, policier pour le jeu %s, tourné vers %s", nom, tostring(policier(p)), if vers == ped then "vous" else "le corps"))
    end)
    return true
end
local function suivre_figurants(dt: number)
    for i = #figurants, 1, -1 do
        local q = figurants[i]
        q.t -= dt
        if q.t <= 0 or not existe(q.p) then
            troupe:release(q.p)
            table.remove(figurants, i)
        end
    end
end
vise.exports.provide("affaires.essai_temoin", function(): boolean
    local ped, c = joueur(), corps[#corps]
    return ped ~= nil and c ~= nil and figurant(ped, "0x1DAA0FB76A94FC2C", 9, c.h, "témoin")
end)
vise.exports.provide("affaires.essai_policier", function(): boolean
    local ped, c = joueur(), corps[#corps]
    return ped ~= nil and figurant(ped, vise.mm3_64("s_m_x_ha_policeambient_00"), 9, if c ~= nil then c.h else nil, "policier")
end)
vise.exports.provide("affaires.essai_dossier", function(): boolean -- sans étoile : pour essayer la reconnaissance
    if joueur() == nil then
        return false
    end
    d_essai[qui()], dossiers[qui()] = true, T + DOSSIER
    notifier("Test: the police have your fingerprints, but are not looking for you.", true)
    return true
end)
vise.exports.provide("affaires.essai_etat", function(): boolean
    local ped = joueur()
    if ped == nil then
        return false
    end
    gants_t = -99
    local fin, c = dossiers[qui()], corps[#corps]
    notifier(string.format("Bodies: %d%s. Police: %s. Gloves: %s. Stars: %d.", #corps,
        if c == nil then "" else " (" .. (if next(c.empreintes) == nil then "no prints" else "your prints") .. (if c.etat == "coffre" then ", in a trunk" elseif c.etat == "porte" then ", carried" else "") .. ")",
        if fin == nil then "no prints" else string.format("have your prints for %d min", math.ceil((fin - T) / 60)), if gants(ped, T) then "yes" else "no", etoiles(ped)), true)
    return true
end)
vise.exports.provide("affaires.essai_zero", function(): boolean
    local ped = joueur()
    if ped == nil then
        return false
    end
    for _, c in table.clone(corps) do
        lacher(c)
    end
    for _, q in figurants do
        q.t = 0
    end
    table.clear(dossiers)
    table.clear(d_essai)
    table.clear(a_lancer)
    table.clear(reconnus)
    appel("PLAYER::CLEAR_PLAYER_WANTED_LEVEL", "h->", ped)
    absoudre(ped)
    local i, a = etat_identite(ped)
    log(string.format("remise à zéro : identité %d, apparence %d", i, a))
    sauver()
    notifier("Test: everything is back to zero.", true)
    return true
end)

-- Mesure (menu de VISE) : quelle commande du jeu donne le visage sans la tenue ? À faire en étant recherché.
local mesure: { pas: number, t: number }? = nil
local function connaitre(ped: string, a: boolean, b: boolean)
    for _, f in FACTIONS do
        appel("LAW::_SET_RECOGNITION_FOR_PED", "h,u32,h,b,b->", ped, f, AUCUN, a, b)
    end
end
local ETAPES: { { nom: string, f: (string) -> () } } = {
    { nom = "départ", f = function() end },
    { nom = "tout oublié", f = absoudre },
    { nom = "connu (oui, non)", f = function(ped) connaitre(ped, true, false) end },
    { nom = "tout oublié", f = absoudre },
    { nom = "connu (non, oui)", f = function(ped) connaitre(ped, false, true) end },
}
local function mesurer(ped: string, pas: number)
    local q = mesure
    if q == nil then
        return
    end
    q.t += pas
    if q.t < 3 then
        return
    end
    q.t = 0
    if q.pas > 0 then
        local i, a = etat_identite(ped)
        log(string.format("mesure : après « %s » : identité %d, apparence %d, étoiles %d", ETAPES[q.pas].nom, i, a, etoiles(ped)))
    end
    q.pas += 1
    if ETAPES[q.pas] == nil then
        mesure = nil
        notifier("Test: measuring is done.", true)
        return
    end
    ETAPES[q.pas].f(ped)
end
vise.exports.provide("affaires.essai_mesure", function(): boolean
    local ped = joueur()
    if ped == nil or mesure ~= nil or etoiles(ped) == 0 then
        return false
    end
    mesure = { pas = 0, t = 3 }
    notifier("Test: measuring for 15 seconds. Watch the red icons.", true)
    return true
end)

-- L'icône rouge : la case « duo » de la rangée du jeu, avec notre image. Le module natif l'allume (voir src/loose_ends.c).
local CASE_DUO = "0xE5313D9EDC38CA08" -- image d'origine de la case
local image: any = nil
local marque_icone = math.random(1000, 99999) -- distingue les chargements du script
local icone, icone_n, icone_t, sans_image = false, 0, 99.0, false
local function icone_empreinte(oui: boolean, pas: number)
    icone_t += pas
    if oui ~= icone then
        if oui and image == nil and not sans_image then
            local ok, cle, raison = pcall((vise :: any).gameui.picture_load, "lib/loose_ends/empreinte_rouge.png", "loose_ends_empreinte_rouge") -- la case duo a un fond blanc et une image rouge : disque plein, empreinte découpée
            if ok and cle ~= nil and cle ~= false then
                image = cle
            else
                sans_image = true
                log("icône : image refusée : " .. tostring(if ok then raison else cle))
            end
        end
        if image == nil then
            return
        end
        if oui then
            local ok, fait, raison = pcall((vise :: any).gameui.picture_bind, CASE_DUO, image)
            if not (ok and fait == true) then
                sans_image, image = true, nil
                log("icône : image pas posée : " .. tostring(if ok then raison else fait))
                return
            end
        end
        icone, icone_t = oui, 99
        log("icône : " .. (if oui then "demandée" else "retirée"))
    end
    if icone_t >= 2 and (icone or icone_n % 2 == 1) then
        icone_n += if icone == (icone_n % 2 == 1) then 2 else 1 -- impair : allumée
        icone_t = 0
        pcall(vise.storage.set, "icone", string.format("%d%d;%d", marque_icone, icone_n, if icone then 1 else 0))
    end
end

-- Boucle -------------------------------------------------------------------------------------------------
local attente = 0.0
local annexe_en_panne = false
local dernier_ped: string? = nil
vise.on_tick(function(dt: number)
    pcall(troupe.tick, troupe, dt) -- fait apparaître les corps d'essai demandés
    attente += dt
    if attente < PAS then
        return
    end
    local pas = math.min(attente, 1)
    attente = 0
    local ped = joueur()
    if ped == nil then
        return
    end
    if suivre_partie() then -- l'ancienne partie est oubliée
        for _, c in table.clone(corps) do
            lacher(c)
        end
        table.clear(touches)
        table.clear(oublies)
        table.clear(fouilles)
        table.clear(corps_essai)
        table.clear(a_lancer)
        table.clear(reconnus)
        n_touches, identifie, essais_id, recherche_avant = 0, false, 0, false
    end
    if en_mission() then -- l'histoire a ses propres règles
        for _, c in table.clone(corps) do
            lacher(c)
        end
        table.clear(touches)
        montrer({})
        icone_empreinte(false, pas)
        return
    end
    if ped ~= dernier_ped then
        dernier_ped = ped
        gants_t = -99
        for _, c in table.clone(corps) do -- partie chargée : ces corps n'existent plus
            if not existe(c.h) then
                lacher(c)
            end
        end
    end
    T += pas
    suivre_figurants(pas)
    local voisins = liste("PED::GET_PED_NEARBY_PEDS", "h,buf,i32->", ped, -1)
    for h, t in corps_essai do -- mesure : ce que le jeu dit du corps d'essai, une seconde après
        if not existe(h) then
            corps_essai[h] = nil
        elseif t >= 0 then
            corps_essai[h] = if t >= 1 then -1 else t + pas
            if t >= 1 then
                log(string.format("essai : mort pour le jeu %s, santé %d, au sol %s, dans la liste des voisins %s", tostring(vrai("ENTITY::IS_ENTITY_DEAD", "h->b", h)),
                    nombre("ENTITY::GET_ENTITY_HEALTH", "h->i32", h), tostring(vrai("PED::_IS_PED_LYING_DOWN", "h->b", h)), tostring(table.find(voisins, h) ~= nil)))
            end
        end
    end
    contacts(ped, voisins)
    local jauges: { [string]: number } = {}
    local jx, jy = position(ped)
    for _, c in table.clone(corps) do
        if table.find(corps, c) == nil or jx == nil then
            continue
        end
        situer(ped, c, pas)
        if disparu(c, pas) then
            continue
        end
        local loin = (c.x - jx) ^ 2 + (c.y - jy) ^ 2 > LOIN * LOIN
        if not loin then
            c.loin = nil
            -- Vous êtes là, le corps non : le jeu l'a enlevé.
            c.perdu = if c.etat == "libre" and not existe(c.h) then c.perdu + pas else 0
            if c.perdu > 8 then
                log("corps enlevé par le jeu : oublié")
                lacher(c)
            elseif not betes(c, voisins, pas) then
                suivre_appel(c, pas)
                if table.find(corps, c) ~= nil then
                    regards(ped, c, voisins, pas, jauges)
                end
            end
            continue
        end
        if c.loin == nil and c.etat ~= "porte" then
            local cle = if c.etat == "coffre" then "voiture" elseif c.betes then "betes" elseif c.gens >= 3 then "foule" elseif c.gens > 0 then "quelques" else "desert"
            c.loin = hasard((OUBLI :: any)[cle])
            log(string.format("corps laissé derrière vous (%s) : %.0f s", cle, c.loin))
        end
        suivre_appel(c, pas)
        if c.loin ~= nil and table.find(corps, c) ~= nil then
            c.loin -= pas
            if c.loin <= 0 then
                if c.betes then
                    efface(c, "The animals got to the body. Nothing left of your prints.")
                else
                    trouve(c, "trouvé en votre absence")
                end
            end
        end
    end
    suivre_dossier(ped, voisins, pas, etoiles(ped) > 0, jauges)
    if not annexe_en_panne then -- une erreur ici n'arrête pas le mod
        local ok, err = pcall(function()
            mesurer(ped, pas)
            icone_empreinte(dossiers[qui()] ~= nil and etoiles(ped) > 0, pas)
        end)
        if not ok then
            annexe_en_panne = true
            log("icône : erreur, abandonnée : " .. tostring(err))
        end
    end
    montrer(jauges)
    garde_t += pas
    if garde_t > 20 and next(dossiers) ~= nil then
        sauver()
    end
end)

vise.on_unload(function()
    icone_empreinte(false, 99)
    if image ~= nil then
        pcall((vise :: any).gameui.picture_bind, CASE_DUO, nil)
    end
    for _, c in table.clone(corps) do
        lacher(c)
    end
    montrer({})
end)
log("prêt")
