--[[
Font store: browse the Google Fonts catalog (via the Fontsource API, no key needed)
and download families straight from github.com/google/fonts into the font folder
KOReader scans. New fonts show up in the font menu after a restart.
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

function FontStore:loadCatalog(force)
    if not force and self.fonts then return self.fonts end
    local attr = lfs.attributes(CATALOG_FILE)
    if not force and attr and os.time() - attr.modification < CATALOG_MAX_AGE then
        local ok, data = pcall(rapidjson.load, CATALOG_FILE)
        if ok and type(data) == "table" and #data > 0 then
            self.fonts = data
            return data
        end
    end
    return nil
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
        local f = io.open(CATALOG_FILE, "w")
        if f then f:write(rapidjson.encode(data)); f:close() end
        self.fonts = data
        done(data)
    end)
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
    for _, f in ipairs(list) do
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
            text = _("Search…"),
            callback = function() self:promptSearch() end,
        },
        {
            text = _("Installed"),
            callback = function()
                local installed = {}
                for _, f in ipairs(fonts) do
                    if isInstalled(f.family) then installed[#installed + 1] = f end
                end
                self:pushList(_("Installed"), installed)
            end,
        },
    }
    for _, c in ipairs(Catalog.CATEGORIES) do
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

function FontStore:pushList(title, list)
    local m = self.menu
    m.item_table.title = m.title
    table.insert(m.item_table_stack, m.item_table)
    m:switchItemTable(title, self:fontItems(list))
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
                        self:pushList(T(_("Search: %1"), q), Catalog.search(self.fonts, q))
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
    NetworkMgr:runWhenOnline(function()
        local msg = InfoMessage:new{ text = T(_("Looking up %1…"), f.family) }
        UIManager:show(msg)
        UIManager:forceRePaint()
        local files, total, err
        for _, license in ipairs(Catalog.LICENSE_DIRS) do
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
    if self.menu then self.menu:updateItems() end
    UIManager:askForRestart(T(_("%1 installed. Restart KOReader now to use it?"), f.family))
end

return FontStore
