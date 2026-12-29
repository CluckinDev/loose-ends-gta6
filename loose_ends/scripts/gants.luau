--!strict
-- Loose Ends : les gants (27/12, demandé). Vous mettez le bandeau du jeu : des gants noirs viennent avec, et vous ne
-- laissez pas d'empreintes. Vous l'enlevez : ils s'en vont. Rien d'autre à gérer.
--
-- La pièce est ajoutée à une copie de ce que vous portez, puis le tout est remis, comme le jeu le fait pour une capuche.
-- Les gants unis n'existent que chez les PNJ : le jeu ne les connaît qu'une fois chargée une tenue qui en a.
-- Références des pièces : catalogue de Kerosene (MIT, ACDevkit et contributeurs).
--
-- Script VISE (Luau). GPL-3.0-or-later.
local ok_tenue, Tenue = pcall(require, "infiltration_tenue") -- celle d'Undercover
local function log(m: string)
    vise.log(string.sub("gants: " .. m, 1, 300))
end
if not vise.native.available() then
    return
end
if not ok_tenue then
    log("Undercover absent : pas de gants")
    return
end

local function categories(noms: string): { [number]: boolean }
    local t: { [number]: boolean } = {}
    for nom in string.gmatch(noms, "%S+") do
        for _, avant in { "", "alt", "proxy" } do
            t[bit32.band(vise.joaat(avant .. nom), 0xFFFFFFFF)] = true
        end
    end
    return t
end
local BANDEAU = categories("bandanas masks wraps")
BANDEAU[0xBF718B3A], BANDEAU[0xD2F55047], BANDEAU[0x398A31B5] = true, true, true -- cagoules
local GANTS = categories("gloves")
local BASE = 0x44E21C90
local NOTRES: { [number]: boolean } = {} -- tous nos modèles : des gants de PNJ, jamais les vôtres
local PAS = 0.5 -- s : relecture même si rien ne bouge ; un changement de pièce, lui, est vu à l'image même
local STABLE = 1.5 -- s : sans les gants après ce temps, c'est une autre tenue
local POSES_MAX = 4 -- en 10 s : ne pas se battre contre le jeu
local ESSAI = 60.0 -- s : gants gardés sans bandeau pendant qu'on choisit le modèle

-- { nom, pièce, variante, modèles de PNJ dont une tenue a ces gants }
type Paire = { nom: string, kit: number, var: number, modeles: { string } }
local TAC_H, TAC_F = { "0x25AAF93C4A9F21E7", "0x840523A8D5E06B7F" }, { "0x3E2058C81FAEA6EE", "0x8EAF250247F58274" }
local FA, FB = { "0x3812A0BCF4385975", "0xFA25FE0CDAF5B302" }, { "0x25AAF93C4A9F21E7", "0x326D9D8326B0AAB7" }
local CAS = { "0x840523A8D5E06B7F", "0xF696E2E66386F821" }
local CHOIX: { homme: { Paire }, femme: { Paire } } = {
    homme = {
        { nom = "Tactical A", kit = 0x09C7E16E, var = BASE, modeles = TAC_H },
        { nom = "Tactical B", kit = 0x6798C8E9, var = BASE, modeles = FB },
        { nom = "Tactical C", kit = 0x48A08151, var = 0x4C281F72, modeles = { "0x70B312E416B5E7CA", "0xA818DEF90575E389" } },
        { nom = "Tactical D", kit = 0x3334CCC7, var = 0x4C281F72, modeles = FB },
        { nom = "Tactical E", kit = 0x09C7E16E, var = 0xB8CCC339, modeles = TAC_H },
        { nom = "Casual A", kit = 0x90BBFCD1, var = BASE, modeles = CAS },
        { nom = "Casual B", kit = 0x86935007, var = 0x2DB575F0, modeles = CAS },
        { nom = "Casual C", kit = 0x25271890, var = BASE, modeles = { "0x1532E68F8CBDF5A2", "0x326D9D8326B0AAB7" } },
        { nom = "Disposable", kit = 0x1BDC3D3B, var = BASE, modeles = CAS },
        { nom = "Work", kit = 0x3DF997D0, var = BASE, modeles = { "0x840523A8D5E06B7F", "0xDCBF5A4D7C7A6D20" } },
    },
    femme = {
        { nom = "Tactical A", kit = 0x22ED33DA, var = BASE, modeles = TAC_F },
        { nom = "Tactical B", kit = 0x14AB9757, var = BASE, modeles = FA },
        { nom = "Tactical C", kit = 0x22ED33DA, var = 0x4C281F72, modeles = TAC_F },
        { nom = "Tactical D", kit = 0x590BBF19, var = 0x4C281F72, modeles = FA },
        { nom = "Tactical E", kit = 0x22ED33DA, var = 0xB8CCC339, modeles = TAC_F },
        { nom = "Casual A", kit = 0x7A5B5BCB, var = BASE, modeles = { "0x13CCF5FA3EF5168C", "0x18D8649A7495B197" } },
        { nom = "Casual B", kit = 0x5CE03862, var = BASE, modeles = { "0x32BAAEA3FF5D1245", "0x7F9633A658AC8BDD" } },
        { nom = "Disposable", kit = 0x9FB60164, var = BASE, modeles = { "0x2916A0D48994052D", "0x6E0832FEAA94C591" } },
        { nom = "Work A", kit = 0x76F2EC5F, var = BASE, modeles = { "0x29579656FC2E790B", "0x6B13B6B43F959856" } },
        { nom = "Work B", kit = 0xA89263D4, var = BASE, modeles = { "0x1FCBB1C72C678314", "0xF5F0E89DCD5005DA" } },
    },
}

for _, l in { CHOIX.homme, CHOIX.femme } do
    for _, c in l do
        NOTRES[c.kit] = true
    end
end

local function appel(nom: string, sig: string, ...: any): (boolean, ...any)
    return pcall(vise.native.call, nom, sig, ...)
end
local function vrai(nom: string, sig: string, ...: any): boolean
    local ok, r = appel(nom, sig, ...)
    return ok and r == true
end
local VIDE = string.rep("\0", 8)

-- État --------------------------------------------------------------------------------------------------
local T, prochain = 0.0, 0.0
local ped_vu: string? = nil
local bandeau, bandeau_depuis = false, 0.0
local autres_gants = false -- des gants à vous, sans rapport avec le bandeau
local force_fin = -1.0
local echecs, reessai = 0, 0.0
local arrete = false -- une tenue est revenue incomplète : on n'y touche plus de la partie
local posee: number? = nil -- la pièce que nous avons mise
local travail: any = nil
local tenue_pnj: string? = nil -- demande gardée tant que les gants sont portés
do
    local v = vise.storage.get("gants_pose")
    posee = if type(v) == "number" and v > 0 then v else nil
end
local function noter_pose(kit: number?)
    posee = kit
    vise.storage.set("gants_pose", kit or 0)
end
local function rendre_pnj()
    if tenue_pnj ~= nil then
        appel("MISC::_RELEASE_OUTFIT_REQUEST", "h->", tenue_pnj)
        tenue_pnj = nil
    end
end
local function sexe(ped: string): string
    return if vrai("PED::IS_PED_MALE", "h->b", ped) then "homme" else "femme"
end
local function rang(s: string): number
    local n = vise.storage.get("gants_" .. s)
    local l = (CHOIX :: any)[s]
    return if type(n) == "number" and l[n] ~= nil then n else #l -- « Work Gloves 2 », choisis (27/12)
end

-- Les tenues d'un modèle de PNJ.
local function tenues(modele: string): { number }
    local l: { number } = {}
    local ok, brut = appel("MISC::_GET_KIT_ENTRIES_FOR_MODEL", "u64->u64", modele)
    local a = if ok then tonumber(brut) else nil
    if a == nil or a < 0x10000 or a >= 0x7FFFFFFFF000 then
        return l
    end
    local tete = vise.memory.read(a, 0x28)
    if tete == nil or buffer.len(tete) < 0x28 then
        return l
    end
    local n, taille = buffer.readu32(tete, 8), buffer.readu32(tete, 0x10)
    if n == 0 or n > 400 or taille < 4 or taille > 64 then
        log(string.format("liste des tenues illisible : %d de %d octets", n, taille))
        return l
    end
    local b = vise.memory.read(a + 0x28, n * taille)
    if b ~= nil and buffer.len(b) >= n * taille then
        for i = 0, math.min(n, 12) - 1 do
            table.insert(l, buffer.readu32(b, i * taille))
        end
    end
    return l
end

-- Préparer : les gants chargés d'avance, pour qu'ils arrivent avec le bandeau ------------------------------
local prep: any = nil -- { paire, coll, pret, demandes, t, suivante, chargee }
local function lacher_prep()
    if prep ~= nil then
        Tenue.rendre(prep.coll)
        prep = nil
    end
    rendre_pnj()
end
local function inserer(coll: number, paire: Paire): boolean
    return vrai("MISC::_INSERT_OUTFIT_COLLECTION_ITEM", "i32,u64->b", coll, string.format("0x%08X%08X", paire.var, paire.kit))
end
local function preparer(paire: Paire, dt: number)
    if prep ~= nil and prep.paire ~= paire then
        lacher_prep()
    end
    if prep == nil then
        local ok, c = appel("MISC::_REQUEST_OUTFIT_COLLECTION", "->i32")
        if not ok or type(c) ~= "number" then
            return
        end
        prep = { paire = paire, coll = c, pret = false, demandes = nil, t = 0.0, suivante = 0.0, prochain = 0.0, rate = false }
    end
    local w = prep
    if w.pret or w.rate then
        return
    end
    w.t += dt
    if w.t < w.prochain then
        return
    end
    w.prochain = w.t + 0.1
    if inserer(w.coll, paire) then
        w.pret = true
        appel("VISE::_LOAD_OUTFIT_COLLECTION", "i32->b", w.coll) -- gardée : les gants restent chargés
        log(string.format("%s prêts après %.1f s", paire.nom, w.t))
        return
    end
    if w.demandes == nil then -- toutes les tenues de PNJ à essayer
        w.demandes = {}
        for _, m in paire.modeles do
            for _, t in tenues(m) do
                table.insert(w.demandes, { m, t })
            end
        end
        log(string.format("%s pas encore connus du jeu : %d tenue(s) de PNJ à essayer", paire.nom, #w.demandes))
    end
    if tenue_pnj ~= nil then
        if not vrai("MISC::_HAS_OUTFIT_REQUEST_LOADED", "h->b", tenue_pnj) then
            if w.t < w.suivante then
                return
            end
        elseif not w.chargee then
            w.chargee = true -- chargée : on réessaie la pièce au prochain passage
            return
        end
        rendre_pnj()
    end
    w.chargee = false
    local d = table.remove(w.demandes, 1)
    if d == nil then
        w.rate = true
        log("aucune tenue de PNJ n'apporte " .. paire.nom)
        return
    end
    local ok, r = appel("VISE::_REQUEST_MODEL_OUTFIT", "u64,u32->h", d[1], d[2])
    if ok and type(r) == "string" and #r == 16 and string.sub(r, 1, 8) ~= VIDE then
        tenue_pnj, w.suivante = r, w.t + 4
    end
end

-- Changer une seule pièce ---------------------------------------------------------------------------------
local poses: { number } = {} -- heures des dernières poses
local function finir(ok: boolean, m: string)
    local w = travail
    travail = nil
    if w ~= nil then
        Tenue.rendre(w.coll)
        Tenue.rendre(w.avant)
    end
    log(m)
    if ok then
        echecs = 0
    else
        echecs += 1
        reessai = T + 3 * echecs
    end
end
local function sans_gants(l: { any }): { any }
    local v: { any } = {}
    for _, p in l do
        if not GANTS[p.cat] then
            table.insert(v, p)
        end
    end
    return v
end

-- La tenue d'après, préparée d'avance (0.4.4) : habits + masque + gants tant que vous n'avez rien, habits seuls tant que
-- vous êtes masqué. Le masque arrive, elle est déjà chargée : les gants sont posés à la même image.
local avance: any = nil -- { cle, coll, requete, paire, prete }
local function lacher_avance()
    if avance ~= nil then
        Tenue.rendre(avance.coll)
        avance = nil
    end
end
local function cle_de(l: { any }, avec: string?, sans_bandeau: boolean): string
    local t: { string } = {}
    for _, p in l do
        if not GANTS[p.cat] and not (sans_bandeau and BANDEAU[p.cat]) then
            table.insert(t, string.format("%08X:%08X", p.kit, p.var))
        end
    end
    if avec ~= nil then
        table.insert(t, avec)
    end
    table.sort(t)
    return table.concat(t, " ")
end
local function prevoir(ped: string, l: { any }, paire: Paire, s: string)
    local masque: string? = nil
    if bandeau then
        for _, p in l do
            if BANDEAU[p.cat] then
                masque = string.format("%08X:%08X", p.kit, p.var)
            end
        end
        if masque ~= nil and vise.storage.get("gants_masque_" .. s) ~= masque then
            vise.storage.set("gants_masque_" .. s, masque) -- le prochain sera sans doute le même
        end
    else
        local v = vise.storage.get("gants_masque_" .. s)
        masque = if type(v) == "string" and #v == 17 then v else nil
        if masque == nil then
            return
        end
    end
    local cle = (if bandeau then "sans " else "avec ") .. cle_de(l, if bandeau then nil else masque, true)
    if avance == nil or avance.cle ~= cle or avance.paire ~= paire then
        lacher_avance()
        local coll = Tenue.copier(ped)
        if coll == nil then
            return
        end
        avance = { cle = cle, coll = coll, paire = paire, prete = false, rate = false }
        for _, p in l do
            if GANTS[p.cat] or BANDEAU[p.cat] then
                appel("MISC::_REMOVE_OUTFIT_COLLECTION_ITEM", "i32,u32->b", coll, p.kit)
            end
        end
        if not bandeau then
            local m = masque :: string
            local piece = "0x" .. string.sub(m, 10, 17) .. string.sub(m, 1, 8)
            avance.rate = not vrai("MISC::_INSERT_OUTFIT_COLLECTION_ITEM", "i32,u64->b", coll, piece) or not inserer(coll, paire)
        end
        avance.rate = avance.rate or not vrai("VISE::_LOAD_OUTFIT_COLLECTION", "i32->b", coll)
        if avance.rate then
            log("tenue d'avance refusée")
        end
    end
    local a = avance
    if a.rate or a.prete then
        return
    end
    if a.requete == nil then
        local ok, q = appel("MISC::_GET_APPEARANCE_OF_OUTFIT_COLLECTION", "i32->h", a.coll)
        if not ok or type(q) ~= "string" or #q ~= 16 or string.sub(q, 1, 8) == VIDE then
            return
        end
        a.requete = q
    end
    if vrai("MISC::_HAS_OUTFIT_REQUEST_LOADED", "h->b", a.requete) then
        a.prete = true
        log("tenue d'avance prête (" .. (if bandeau then "sans" else "avec") .. " gants)")
    end
end

local avancer: (number) -> ()
local function commencer(ped: string, l: { any }, paire: Paire?)
    local a = avance
    if a ~= nil and a.requete ~= nil and (paire == nil or a.paire == paire)
        and a.cle == (if paire ~= nil then "avec " else "sans ") .. cle_de(l, nil, false) then
        avance = nil -- elle passe au travail en cours, qui la rendra
        travail = { ped = ped, coll = a.coll, avant = Tenue.copier(ped), requete = a.requete, paire = paire, t = 0.0, phase = "charge", avant_l = l }
        if travail.avant == nil then
            finir(false, "copie de votre tenue refusée")
            return
        end
        table.insert(poses, T)
        avancer(0)
        return
    end
    local coll, avant = Tenue.copier(ped), Tenue.copier(ped)
    travail = { ped = ped, coll = coll, avant = avant, paire = paire, t = 0.0, phase = "charge", avant_l = l }
    if coll == nil or avant == nil then
        finir(false, "copie de votre tenue refusée")
        return
    end
    for _, p in l do
        if GANTS[p.cat] then
            appel("MISC::_REMOVE_OUTFIT_COLLECTION_ITEM", "i32,u32->b", coll, p.kit)
        end
    end
    if paire ~= nil and not inserer(coll, paire) then
        lacher_prep() -- plus chargés : on recommence la préparation
        finir(false, paire.nom .. " refusés")
        return
    end
    if not vrai("VISE::_LOAD_OUTFIT_COLLECTION", "i32->b", coll) then
        finir(false, "chargement refusé")
        return
    end
    table.insert(poses, T)
    avancer(0) -- tout est déjà en mémoire : la pose peut se faire à cette image
end
avancer = function(dt: number)
    local w = travail
    w.t += dt
    if w.phase == "charge" then
        if w.t > 8 then
            finir(false, "chargement trop long")
            return
        end
        if w.requete == nil then
            local ok, r = appel("MISC::_GET_APPEARANCE_OF_OUTFIT_COLLECTION", "i32->h", w.coll)
            if not ok or type(r) ~= "string" or #r ~= 16 or string.sub(r, 1, 8) == VIDE then
                return
            end
            w.requete = r
        end
        if not vrai("MISC::_HAS_OUTFIT_REQUEST_LOADED", "h->b", w.requete) then
            return
        end
        if not vrai("INVENTORY::_APPLY_INVENTORY_ITEM_TO_PED", "h,h,b->b", w.ped, w.requete, false) then
            finir(false, "pose refusée")
            return
        end
        w.phase, w.delai = "controle", w.t
        w.controle = w.t + 0.4
    elseif w.phase == "controle" then
        local porte = Tenue.lire(w.ped) or {}
        local part = Tenue.part_base(sans_gants(w.avant_l), porte) -- haut et bas ; un accessoire ôté en route ne compte pas
        local mis = false
        for _, p in porte do
            mis = mis or GANTS[p.cat] == true
        end
        if part >= 0.95 and mis == (w.paire ~= nil) then
            noter_pose(if w.paire ~= nil then w.paire.kit else nil)
            finir(true, string.format("%s, posés en %.2f s", if w.paire ~= nil then w.paire.nom .. " mis" else "gants retirés", w.delai))
        elseif w.t < w.controle then
            return
        elseif part < 0.95 then -- il manque un habit : votre tenue d'avant revient, et on n'insiste pas
            arrete = true
            log(string.format("tenue incomplète (%.0f %%) : je remets celle d'avant", part * 100))
            w.pose = Tenue.mettre(w.ped, w.avant_l, w.avant, log)
            w.phase = "secours"
        else
            finir(false, if mis then "gants pas retirés" else "gants pas portés")
        end
    else
        local r = w.pose.avancer(dt)
        if r ~= nil then
            noter_pose(nil)
            finir(false, "tenue d'avant : " .. r)
        end
    end
end

-- Les pièces portées, brutes : de quoi voir un changement à chaque image sans rien demander d'autre au jeu.
local function brut(ped: string): string?
    local ok, x = appel("PED::_GET_EQUIPPED_ITEM_KIT_DATA_FOR_PED", "h->u64", ped)
    local a = if ok then tonumber(x) else nil
    if a == nil or a < 0x10000 or a >= 0x7FFFFFFFF000 then
        return nil
    end
    local tete = vise.memory.read(a, 0x28)
    if tete == nil or buffer.len(tete) < 0x28 then
        return nil
    end
    local n, taille = buffer.readu32(tete, 8), buffer.readu32(tete, 0x10)
    if n == 0 or n > 90 or taille < 12 or taille > 64 then
        return nil
    end
    local b = vise.memory.read(a + 0x28, n * taille)
    return if b ~= nil then buffer.tostring(b) else nil
end

-- À chaque image --------------------------------------------------------------------------------------------
local vus, pieces_vues = "?", ""
local function deguise(): boolean
    if vise.exports.has("infiltration.role") then
        local ok, role = pcall(vise.exports.call, "infiltration.role")
        if ok and role ~= nil then
            return true
        end
    end
    if vise.exports.has("infiltration.deguise") then -- vrai aussi quand le déguisement est grillé
        local ok, oui = pcall(vise.exports.call, "infiltration.deguise")
        return ok and oui == true
    end
    return false
end
local dernier: string? = nil
local function tick(dt: number)
    T += dt
    if travail ~= nil then
        local _, ped = appel("PLAYER::PLAYER_PED_ID", "->h")
        if ped ~= travail.ped or not vrai("ENTITY::DOES_ENTITY_EXIST", "h->b", ped) then
            finir(false, "personnage changé en route")
            return
        end
        avancer(dt)
        return
    end
    local ok, ped = appel("PLAYER::PLAYER_PED_ID", "->h")
    if not ok or type(ped) ~= "string" or not vrai("ENTITY::DOES_ENTITY_EXIST", "h->b", ped) then
        return
    end
    if ped ~= ped_vu then
        ped_vu, echecs, reessai, bandeau_depuis = ped, 0, T + 2, T
        dernier = nil
        lacher_prep()
        lacher_avance()
    end
    local s = sexe(ped)
    local paire = (CHOIX :: any)[s][rang(s)] :: Paire
    if T >= reessai or prep ~= nil then
        preparer(paire, dt)
    end
    local x = brut(ped)
    if x == dernier and T < prochain then
        return
    end
    dernier, prochain = x, T + PAS
    local l = Tenue.lire(ped)
    if l == nil then
        if pieces_vues ~= "illisible" then
            pieces_vues = "illisible"
            log("tenue illisible")
        end
        return
    end
    local b, nous, autres, traces = false, false, false, {}
    for _, p in l do
        if NOTRES[p.kit] and p.cat == 0 then
            p.cat = vise.joaat("gloves")
        end
        if BANDEAU[p.cat] or GANTS[p.cat] then
            table.insert(traces, string.format("%08X:%08X (%s)", p.kit, p.var, if GANTS[p.cat] then "gants" else "visage"))
        end
        b = b or BANDEAU[p.cat] == true
        if GANTS[p.cat] then
            local a_nous = p.kit == posee or NOTRES[p.kit] == true -- remis avec une tenue, ils restaient : on ne les savait plus à nous
            nous = nous or a_nous
            autres = autres or not a_nous
        end
    end
    -- Mesure (0.4.2) : toutes les pièces portées, à chaque changement, pour savoir comment le jeu range son bandeau.
    local tout: { string } = {}
    for _, p in l do
        if not p.corps then
            table.insert(tout, string.format("%08X/%08X:%08X", p.kit, p.cat, p.var))
        end
    end
    table.sort(tout)
    local ligne = table.concat(tout, " ")
    if ligne ~= pieces_vues then
        pieces_vues = ligne
        log(#tout .. " pièces : " .. string.sub(ligne, 1, 270))
        if #ligne > 270 then
            log("suite : " .. string.sub(ligne, 271, 540))
        end
    end
    local trace = table.concat(traces, ", ")
    if trace ~= vus then
        vus = trace
        log("porté : " .. (if trace == "" then "ni bandeau ni gants" else trace))
    end
    if b ~= bandeau then
        bandeau, bandeau_depuis, echecs, reessai = b, T, 0, 0
    end
    autres_gants = autres
    if posee ~= nil and not nous and T - bandeau_depuis > STABLE then
        noter_pose(nil) -- partis avec un changement de tenue
    end
    if arrete or T < reessai or echecs >= 3 then
        return
    end
    while #poses > 0 and T - poses[1] > 10 do
        table.remove(poses, 1)
    end
    if #poses >= POSES_MAX then
        return
    end
    local voulus = bandeau or T < force_fin
    local mettre = voulus and not autres and (not nous or posee ~= paire.kit or T < force_fin and force_fin - T > ESSAI - 1)
    if not mettre and not (nous and not voulus) then
        if prep ~= nil and prep.pret and not autres and bandeau == nous and T - bandeau_depuis > 1 and not deguise() then
            prevoir(ped, l, paire, s)
        else
            lacher_avance()
        end
        return
    end
    if mettre and (prep == nil or not prep.pret) then
        prochain = 0 -- dès qu'ils sont prêts
        return
    end
    -- Ni mort, ni à terre, ni sous un déguisement d'Undercover.
    if vrai("ENTITY::IS_ENTITY_DEAD", "h->b", ped)
        or vrai("PED::IS_PED_RAGDOLL", "h->b", ped) then
        return
    end
    if deguise() then
        return
    end
    commencer(ped, l, if mettre then paire else nil)
end

vise.on_tick(tick)
vise.on_unload(function()
    if travail ~= nil then
        Tenue.rendre(travail.coll)
        Tenue.rendre(travail.avant)
        travail = nil
    end
    lacher_avance()
    lacher_prep()
end)

-- Pour Loose Ends : pas d'empreintes tant que le bandeau (ou des gants) est porté.
vise.exports.provide("gants.actifs", function(): boolean
    return bandeau or autres_gants or (posee ~= nil)
end)
-- Pour Undercover : la pièce que nous avons ajoutée, ou nil.
vise.exports.provide("gants.piece", function(): number?
    return posee
end)
-- Menu d'essai : le modèle suivant, porté tout de suite (même sans bandeau, une minute).
vise.exports.provide("gants.suivant", function(): boolean
    if travail ~= nil or ped_vu == nil then
        return false
    end
    local s = sexe(ped_vu)
    local l = (CHOIX :: any)[s]
    local n = rang(s)
    if T < force_fin or bandeau then
        n = n % #l + 1
        vise.storage.set("gants_" .. s, n)
    end
    force_fin, echecs, reessai, arrete = T + ESSAI, 0, 0, false
    table.clear(poses)
    prochain = 0
    log(string.format("modèle %d sur %d : %s", n, #l, l[n].nom))
    pcall((vise :: any).gameui.notice, "tip", string.format("Test: gloves %d of %d, %s", n, #l, l[n].nom), "", nil, 5)
    return true
end)
log("prêt")
