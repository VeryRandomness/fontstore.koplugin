-- Pure helpers (no KOReader deps) so spec/selfcheck.lua can test them.
local Catalog = {}

Catalog.CATALOG_URL = "https://api.fontsource.org/v1/fonts?type=google"
Catalog.GITHUB_DIR_URL = "https://api.github.com/repos/google/fonts/contents/%s/%s"
-- google/fonts keeps each family under its license folder.
Catalog.LICENSE_DIRS = { "ofl", "apache", "ufl" }

Catalog.CATEGORIES = {
    { id = "serif", name = "Serif" },
    { id = "sans-serif", name = "Sans serif" },
    { id = "display", name = "Display" },
    { id = "handwriting", name = "Handwriting" },
    { id = "monospace", name = "Monospace" },
}

-- "Noto Sans JP" -> "notosansjp" (the google/fonts folder name; true for ~99% of families)
function Catalog.dirName(family)
    return (family:lower():gsub("[^a-z0-9]", ""))
end

-- Folder names on the device: keep it readable but filesystem-safe (FAT32 on Kobo).
function Catalog.safeName(family)
    return (family:gsub("[^%w%-_ ]", ""))
end

function Catalog.byCategory(fonts, category)
    local out = {}
    for _, f in ipairs(fonts) do
        if f.category == category then out[#out + 1] = f end
    end
    return out
end

function Catalog.search(fonts, query)
    local q = query:lower()
    local out = {}
    for _, f in ipairs(fonts) do
        if f.family:lower():find(q, 1, true) then out[#out + 1] = f end
    end
    return out
end

-- From a GitHub contents listing, keep the font files and their total size.
function Catalog.fontFiles(listing)
    local files, total = {}, 0
    for _, e in ipairs(listing) do
        local ext = e.type == "file" and e.name:lower():match("%.(%w+)$")
        if (ext == "ttf" or ext == "otf") and e.download_url then
            files[#files + 1] = { name = e.name, url = e.download_url, size = e.size or 0 }
            total = total + (e.size or 0)
        end
    end
    return files, total
end

function Catalog.humanSize(bytes)
    if bytes >= 1024 * 1024 then return string.format("%.1f MB", bytes / 1024 / 1024) end
    return string.format("%d KB", math.ceil(bytes / 1024))
end

function Catalog.describe(f)
    local styles = {}
    for _, s in ipairs(f.styles or {}) do styles[#styles + 1] = s end
    table.sort(styles)
    return string.format("%d weight%s, %s", #(f.weights or {}), #(f.weights or {}) == 1 and "" or "s",
        table.concat(styles, " + "))
end

return Catalog
