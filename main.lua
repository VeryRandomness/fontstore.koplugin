--[[
Font store: browse the Google Fonts catalog (via the Fontsource API, no key needed)
and Nico Verbruggen's e-reader fonts, and download families straight from GitHub into
the font folder KOReader scans. New fonts show up in the font menu after a restart.
]]
local ConfirmBox = require("ui/widget/confirmbox")
local DataStorage = require("datastorage")
local Dispatcher = require("dispatcher")
local InfoMessage = require("ui/widget/infomessage")
local InputDialog = require("ui/widget/inputdialog")
local Menu = require("ui/widget/menu")
local NetworkMgr = require("ui/network/manager")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local ffiutil = require("ffi/util")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local rapidjson = require("rapidjson")
local util = require("util")
local _ = require("gettext")
local T = ffiutil.template
local Catalog = require("fontstore_catalog")

local CATALOG_FILE = DataStorage:getSettingsDir() .. "/fontstore_catalog.json"
local CATALOG_MAX_AGE = 30 * 24 * 3600
local NV_FILE = DataStorage:getSettingsDir() .. "/fontstore_nv.json"
local NV_MAX_AGE = 7 * 24 * 3600
-- His collection zips, kept so installing more fonts from a collection doesn't re-download it.
local NV_ZIP_DIR = DataStorage:getDataDir() .. "/cache/fontstore"

-- Kobo sets EXT_FONT_DIR=/mnt/onboard/fonts (the usual sideload folder, survives KOReader
-- reinstalls); elsewhere fall back to KOReader's own fonts folder. Both are scanned recursively.
local function fontRoot()
    return (os.getenv("EXT_FONT_DIR") or ""):match("[^;]+") or "./fonts"
end

local function familyDir(family)
    return fontRoot() .. "/" .. Catalog.safeName(family)
end

local function isInstalled(family)
    return util.directoryExists(familyDir(family))
end

-- Returns body (or true when sink is a file), or nil + error.
local function httpGet(url, file_path)
    local http = require("socket.http")
    local ltn12 = require("ltn12")
    local socket = require("socket")
    local socketutil = require("socketutil")
    local body = {}
    local sink
    if file_path then
        -- Big CJK families are 10+ MB over slow e-reader Wi-Fi: allow 5 minutes per file.
        socketutil:set_timeout(socketutil.FILE_BLOCK_TIMEOUT, 300)
        sink = socketutil.file_sink(io.open(file_path, "wb"))
    else
        socketutil:set_timeout(socketutil.LARGE_BLOCK_TIMEOUT, socketutil.LARGE_TOTAL_TIMEOUT)
        sink = socketutil.table_sink(body)
    end
    local code, _headers, status = socket.skip(1, http.request{
        url = url,
        sink = sink,
        headers = { ["Accept"] = "application/json" },
    })
    socketutil:reset_timeout()
    if code ~= 200 then
        logger.warn("FontStore: GET", url, "failed:", code, status)
        return nil, tostring(status or code)
    end
    return file_path and true or table.concat(body)
end

local FontStore = WidgetContainer:extend{
    name = "fontstore",
    is_doc_only = false,
}

function FontStore:init()
    self:onDispatcherRegisterActions()
    self.ui.menu:registerToMainMenu(self)
end

function FontStore:onDispatcherRegisterActions()
    Dispatcher:registerAction("fontstore_show",
        { category = "none", event = "ShowFontStore", title = _("Font store"), general = true })
end

function FontStore:addToMainMenu(menu_items)
    menu_items.fontstore = {
        text = _("Font store"),
        sorting_hint = "more_tools",
        callback = function() self:onShowFontStore() end,
    }
end

local function loadCache(path, max_age)
    local attr = lfs.attributes(path)
    if attr and os.time() - attr.modification < max_age then
        local ok, data = pcall(rapidjson.load, path)
        if ok and type(data) == "table" and next(data) then return data end
    end
end

local function saveCache(path, data)
    local f = io.open(path, "w")
    if f then f:write(rapidjson.encode(data)); f:close() end
end

function FontStore:loadCatalog()
    self.fonts = self.fonts or loadCache(CATALOG_FILE, CATALOG_MAX_AGE)
    return self.fonts
end

-- Downloads the catalog (needs network), then calls done(fonts).
function FontStore:fetchCatalog(done)
    NetworkMgr:runWhenOnline(function()
        local msg = InfoMessage:new{ text = _("Downloading font list…") }
        UIManager:show(msg)
        UIManager:forceRePaint()
        local body, err = httpGet(Catalog.CATALOG_URL)
        UIManager:close(msg)
        local ok, data = pcall(rapidjson.decode, body or "")
        if not body or not ok or type(data) ~= "table" or #data == 0 then
            UIManager:show(InfoMessage:new{ text = T(_("Could not download the font list.\n\n%1"), err or "") })
            return
        end
        table.sort(data, function(a, b) return a.family:lower() < b.family:lower() end)
        saveCache(CATALOG_FILE, data)
        self.fonts = data
        done(data)
    end)
end

-- Nico Verbruggen's collections: { core = {families}, extra = {families} }, then done(nv).
function FontStore:fetchNV(done)
    NetworkMgr:runWhenOnline(function()
        local msg = InfoMessage:new{ text = _("Downloading font list…") }
        UIManager:show(msg)
        UIManager:forceRePaint()
        local nv, err = {}, nil
        local body
        body, err = httpGet(Catalog.NV_RELEASE_URL)
        local ok, release = pcall(rapidjson.decode, body or "")
        local tag = body and ok and type(release) == "table" and release.tag_name
        for __, c in ipairs(tag and Catalog.NV_COLLECTIONS or {}) do
            body, err = httpGet(string.format(Catalog.NV_DIR_URL, c.id, tag))
            local ok2, listing = pcall(rapidjson.decode, body or "")
            if not (body and ok2 and type(listing) == "table") then break end
            nv[c.id] = Catalog.groupNV(listing, c.name, c.id)
        end
        nv.tag = tag
        nv.zips = {}
        for __, c in ipairs(Catalog.NV_COLLECTIONS) do
            nv.zips[c.id] = Catalog.releaseAsset(release, string.format(Catalog.NV_RELAXED_ASSET, c.id))
        end
        nv.own = {}
        for __, own in ipairs(tag and Catalog.NV_OWN or {}) do
            local rel
            body, err = httpGet(string.format(Catalog.NV_OWN_RELEASE_URL, own.repo))
            ok, rel = pcall(rapidjson.decode, body or "")
            local entry = body and ok and Catalog.ownFromRelease(own, rel)
            if entry then nv.own[#nv.own + 1] = entry end -- a missing asset just drops that font
        end
        UIManager:close(msg)
        if not (nv.core and nv.extra and nv.zips.core and nv.zips.extra) then
            UIManager:show(InfoMessage:new{ text = T(_("Could not download the font list.\n\n%1"), err or "") })
            return
        end
        saveCache(NV_FILE, nv)
        self.nv = nv
        done(nv)
    end)
end

-- Whatever NV list we have on hand, even a stale cache; never hits the network.
function FontStore:knownNV()
    return self.nv or loadCache(NV_FILE, math.huge) or {}
end

function FontStore:showNV()
    local function show(nv)
        local items = {
            {
                text = _("His own typefaces (newest)"),
                mandatory = tostring(#nv.own),
                sub_item_table = self:fontItems(nv.own),
            },
        }
        for __, c in ipairs(Catalog.NV_COLLECTIONS) do
            items[#items + 1] = {
                text = _(c.name),
                mandatory = tostring(#nv[c.id]),
                sub_item_table = self:fontItems(nv[c.id]),
            }
        end
        self:pushItems(_("Nico Verbruggen's e-reader fonts"), items)
    end
    self.nv = self.nv or loadCache(NV_FILE, NV_MAX_AGE)
    -- Caches from before v1.3.0 list plain builds: refetch.
    if self.nv and self.nv.zips then show(self.nv) else self:fetchNV(show) end
end

function FontStore:onShowFontStore()
    local fonts = self:loadCatalog()
    if fonts then
        self:showMenu(fonts)
    else
        self:fetchCatalog(function(data) self:showMenu(data) end)
    end
    return true
end

function FontStore:fontItems(list)
    local items = {}
    for __, f in ipairs(list) do
        items[#items + 1] = {
            text = f.family,
            mandatory_func = function() return isInstalled(f.family) and "✓" or nil end,
            callback = function() self:onFontTapped(f) end,
        }
    end
    if #items == 0 then items[1] = { text = _("No fonts found"), select_enabled = false } end
    return items
end

function FontStore:showMenu(fonts)
    local root = {
        {
            -- By the author of the Kobalt reader, tuned for e-ink.
            text = _("Nico Verbruggen's e-reader fonts"),
            callback = function() self:showNV() end,
        },
        {
            text = _("Search…"),
            callback = function() self:promptSearch() end,
        },
        {
            text = _("Installed"),
            callback = function()
                local installed, seen = {}, {}
                local function put(f)
                    -- Libron R is both in his own releases and in the collection: list it once
                    if not seen[f.family] and isInstalled(f.family) then
                        seen[f.family] = true
                        installed[#installed + 1] = f
                    end
                end
                local function add(list)
                    for __, f in ipairs(list or {}) do
                        put(f)
                        -- plain builds from v1.2.0 and earlier: listed so they can be deleted
                        if f.legacy then put({ family = f.legacy }) end
                    end
                end
                add(fonts)
                local nv = self:knownNV()
                add(nv.own); add(nv.core); add(nv.extra)
                self:pushList(_("Installed"), installed)
            end,
        },
    }
    for __, c in ipairs(Catalog.CATEGORIES) do
        local list = Catalog.byCategory(fonts, c.id)
        root[#root + 1] = {
            text = _(c.name),
            mandatory = tostring(#list),
            sub_item_table = self:fontItems(list),
        }
    end
    root[#root + 1] = {
        text = _("Refresh font list"),
        callback = function()
            UIManager:close(self.menu)
            os.remove(NV_FILE)
            self.nv = nil
            self:fetchCatalog(function(data) self:showMenu(data) end)
        end,
    }
    self.menu = Menu:new{
        title = _("Font store"),
        item_table = root,
        covers_fullscreen = true,
        is_borderless = true,
        is_popout = false,
        -- The X button steps back one level (Menu pops item_table_stack), closing at the top.
    }
    UIManager:show(self.menu)
end

function FontStore:pushItems(title, items)
    local m = self.menu
    m.item_table.title = m.title
    table.insert(m.item_table_stack, m.item_table)
    m:switchItemTable(title, items)
end

function FontStore:pushList(title, list)
    self:pushItems(title, self:fontItems(list))
end

function FontStore:promptSearch()
    local dialog
    dialog = InputDialog:new{
        title = _("Search fonts"),
        input_hint = _("Font name, e.g. Lora"),
        buttons = {{
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(dialog) end },
            {
                text = _("Search"),
                is_enter_default = true,
                callback = function()
                    local q = util.trim(dialog:getInputText() or "")
                    UIManager:close(dialog)
                    if q ~= "" then
                        local nv = self:knownNV()
                        local results = Catalog.search(nv.own or {}, q)
                        for __, list in ipairs({ nv.core or {}, nv.extra or {}, self.fonts }) do
                            for __, f in ipairs(Catalog.search(list, q)) do results[#results + 1] = f end
                        end
                        self:pushList(T(_("Search: %1"), q), results)
                    end
                end,
            },
        }},
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function FontStore:onFontTapped(f)
    if isInstalled(f.family) then
        UIManager:show(ConfirmBox:new{
            text = T(_("%1 is installed.\n\nDelete it?"), f.family),
            ok_text = _("Delete"),
            ok_callback = function()
                ffiutil.purgeDir(familyDir(f.family))
                self.menu:updateItems()
                UIManager:askForRestart(_("Font deleted. Restart KOReader to update the font list?"))
            end,
        })
        return
    end
    if f.zip_url then -- his own typefaces: one release zip
        UIManager:show(ConfirmBox:new{
            text = T(_("%1\n%2 · version %3\n\nDownload %4?"), f.family, _(f.collection),
                (f.version or ""):gsub("^v", ""), Catalog.humanSize(f.size)),
            ok_text = _("Download"),
            ok_callback = function() NetworkMgr:runWhenOnline(function() self:downloadZip(f) end) end,
        })
        return
    end
    if f.zip then -- his collection: R build, from the collection zip
        local zip = self.nv and self.nv.zips and self.nv.zips[f.zip]
        if not zip then return end
        local cached = util.fileExists(self:nvZipPath(f.zip))
        UIManager:show(ConfirmBox:new{
            text = T(_("%1\n%2 · %3 styles · about %4"), f.family, _(f.collection), f.styles, Catalog.humanSize(f.size))
                .. "\n\n" .. (cached and _("Install it?")
                    or T(_("This downloads the whole collection once (%1), so later fonts from it install instantly."),
                        Catalog.humanSize(zip.size))),
            ok_text = cached and _("Install") or _("Download"),
            ok_callback = function()
                if cached then return self:installFromCollection(f) end
                NetworkMgr:runWhenOnline(function() self:installFromCollection(f) end)
            end,
        })
        return
    end
    NetworkMgr:runWhenOnline(function()
        local msg = InfoMessage:new{ text = T(_("Looking up %1…"), f.family) }
        UIManager:show(msg)
        UIManager:forceRePaint()
        local files, total, err
        for __, license in ipairs(Catalog.LICENSE_DIRS) do
            local body
            body, err = httpGet(string.format(Catalog.GITHUB_DIR_URL, license, Catalog.dirName(f.family)))
            local ok, listing = pcall(rapidjson.decode, body or "")
            if body and ok and type(listing) == "table" then
                files, total = Catalog.fontFiles(listing)
                if #files > 0 then break end
            end
            -- 403 = GitHub's 60 requests/hour limit; trying more folders won't help.
            if err and err:find("403") then break end
        end
        UIManager:close(msg)
        if not files or #files == 0 then
            local why = (err and err:find("403")) and _("GitHub's download limit was reached. Try again in an hour.")
                or _("This font isn't available as a download (it may be retired or an icon font).")
            UIManager:show(InfoMessage:new{ text = T("%1\n\n%2", f.family, why) })
            return
        end
        UIManager:show(ConfirmBox:new{
            text = T(_("%1\n%2 · %3\n\nDownload %4 file(s), %5?"), f.family, _(f.category or ""),
                Catalog.describe(f), #files, Catalog.humanSize(total)),
            ok_text = _("Download"),
            ok_callback = function() self:download(f, files) end,
        })
    end)
end

-- Extracts the font files (starting with prefix, if given) from zip into f's folder.
-- Returns true, or nil + error after cleaning up the folder.
local function installFromZip(f, zip, prefix)
    local dir = familyDir(f.family)
    util.makePath(dir)
    local reader = require("ffi/archiver").Reader:new()
    local ok, count = reader:open(zip), 0
    if ok then
        for entry in reader:iterate() do
            local name = entry.path:match("[^/]+$")
            if entry.mode == "file" and name and Catalog.wantEntry(name, prefix) then
                if not reader:extractToPath(entry.path, dir .. "/" .. name) then ok = false; break end
                count = count + 1
            end
        end
        reader:close()
    end
    if ok and count > 0 then return true end
    ffiutil.purgeDir(dir) -- never leave a half-installed family behind
    return nil, ok and _("No font files in the download.") or _("Could not unpack the download.")
end

function FontStore:installed(f)
    if self.menu then self.menu:updateItems() end
    UIManager:askForRestart(T(_("%1 installed. Restart KOReader now to use it?"), f.family))
end

function FontStore:failed(err)
    UIManager:show(InfoMessage:new{ text = T(_("Download failed.\n\n%1"), err or "") })
end

function FontStore:downloadZip(f)
    util.makePath(NV_ZIP_DIR)
    local zip = NV_ZIP_DIR .. "/download.zip.part"
    local msg = InfoMessage:new{ text = T(_("Downloading %1…"), f.family) }
    UIManager:show(msg)
    UIManager:forceRePaint()
    local ok, err = httpGet(f.zip_url, zip)
    UIManager:close(msg)
    if ok then ok, err = installFromZip(f, zip) end
    os.remove(zip)
    if ok then self:installed(f) else self:failed(err) end
end

function FontStore:nvZipPath(collection_id)
    return string.format("%s/%s-relaxed-%s.zip", NV_ZIP_DIR, self.nv.tag, collection_id)
end

function FontStore:installFromCollection(f)
    local path = self:nvZipPath(f.zip)
    if not util.fileExists(path) then
        local zip = self.nv.zips[f.zip]
        util.makePath(NV_ZIP_DIR)
        -- drop zips from older releases
        for name in lfs.dir(NV_ZIP_DIR) do
            if name:match("%-relaxed%-" .. f.zip .. "%.zip$") then os.remove(NV_ZIP_DIR .. "/" .. name) end
        end
        local msg = InfoMessage:new{ text = T(_("Downloading %1 (%2)…\nThis is only needed once."),
            _(f.collection), Catalog.humanSize(zip.size)) }
        UIManager:show(msg)
        UIManager:forceRePaint()
        local ok, err = httpGet(zip.url, path .. ".part")
        UIManager:close(msg)
        if ok then ok = os.rename(path .. ".part", path) end
        if not ok then
            os.remove(path .. ".part")
            return self:failed(err)
        end
    end
    local ok, err = installFromZip(f, path, f.prefix)
    if ok then self:installed(f) else self:failed(err) end
end

function FontStore:download(f, files)
    local dir = familyDir(f.family)
    util.makePath(dir)
    for i, file in ipairs(files) do
        local msg = InfoMessage:new{ text = T(_("Downloading %1 (%2/%3)…"), f.family, i, #files) }
        UIManager:show(msg)
        UIManager:forceRePaint()
        local tmp = dir .. "/." .. file.name .. ".part" -- dot-prefixed: FontList skips it
        local ok, err = httpGet(file.url, tmp)
        UIManager:close(msg)
        if ok then ok = os.rename(tmp, dir .. "/" .. file.name) end
        if not ok then
            ffiutil.purgeDir(dir) -- never leave a half-installed family behind
            UIManager:show(InfoMessage:new{ text = T(_("Download failed.\n\n%1"), err or "") })
            return
        end
    end
    self:installed(f)
end

return FontStore
