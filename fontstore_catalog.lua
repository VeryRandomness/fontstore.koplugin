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

-- Nico Verbruggen's ebook-fonts (the Kobalt author). He recommends his "relaxed" (R) builds for
-- KOReader: 35% line height, family name + " R". They only ship as one zip per collection, so the
-- family list comes from the plain files in the repo, and each R family is <plain prefix>_R-*.ttf
-- inside relaxed-<collection>-fonts.zip (checked 1:1 for every family in v2026.08.05).
Catalog.NV_RELEASE_URL = "https://api.github.com/repos/nicoverbruggen/ebook-fonts/releases/latest"
Catalog.NV_DIR_URL = "https://api.github.com/repos/nicoverbruggen/ebook-fonts/contents/fonts/%s?ref=%s"
Catalog.NV_RELAXED_ASSET = "relaxed-%s-fonts.zip"
Catalog.NV_COLLECTIONS = {
    { id = "core", name = "Core collection" },
    { id = "extra", name = "Extra collection" },
}

-- His own typefaces, released from their own repos (newer than, or not yet in, the collection).
-- R builds where he publishes one. Readerly, Cartisse and Sourcerer have no R zip of their own;
-- their R builds (same versions) are in the collection. `legacy` = plain name installed by v1.2.0.
Catalog.NV_OWN_RELEASE_URL = "https://api.github.com/repos/nicoverbruggen/%s/releases/latest"
Catalog.NV_OWN = {
    { repo = "amaron", family = "Amaron R", legacy = "Amaron", asset = "Amaron_R.zip" },
    { repo = "amaron", family = "Amaron Text", asset = "Amaron_Text.zip" }, -- no R build exists
    { repo = "libron", family = "Libron R", legacy = "Libron", asset = "Libron_R.zip" },
}

-- From a GitHub release, the entry for one of NV_OWN, or nil if its asset is missing.
function Catalog.ownFromRelease(own, release)
    for _, a in ipairs(type(release) == "table" and release.assets or {}) do
        if a.name == own.asset and a.browser_download_url then
            return {
                family = own.family, legacy = own.legacy, collection = "His own typefaces",
                version = release.tag_name,
                zip_url = a.browser_download_url, size = a.size or 0,
            }
        end
    end
end

-- Asset URL + size by name from a GitHub release.
function Catalog.releaseAsset(release, name)
    for _, a in ipairs(type(release) == "table" and release.assets or {}) do
        if a.name == name and a.browser_download_url then return { url = a.browser_download_url, size = a.size or 0 } end
    end
end

-- Should this zip entry be installed? Font files, optionally only those starting with prefix.
function Catalog.wantEntry(name, prefix)
    return name:sub(1, 1) ~= "." and Catalog.isFontFile(name) and (not prefix or name:sub(1, #prefix) == prefix)
end

function Catalog.isFontFile(name)
    local ext = name:lower():match("%.(%w+)$")
    return ext == "ttf" or ext == "otf"
end

-- "NV_Publica_Wide-Bold.ttf" -> "NV Publica Wide" (matches the release manifest's family names)
function Catalog.nvFamily(file_name)
    return (file_name:gsub("%-[^%-]*%.%w+$", ""):gsub("_", " "))
end

-- Contents listing of fonts/<collection> -> R families sorted by name. `zip` names the
-- collection zip to extract from, `prefix` the file names to take from it.
function Catalog.groupNV(listing, collection, collection_id)
    local by_family, out = {}, {}
    for _, file in ipairs((Catalog.fontFiles(listing))) do
        local name = Catalog.nvFamily(file.name)
        local f = by_family[name]
        if not f then
            f = {
                family = name .. " R", legacy = name, collection = collection, zip = collection_id,
                prefix = file.name:gsub("%-[^%-]*%.%w+$", "") .. "_R-", styles = 0, size = 0,
            }
            by_family[name] = f
            out[#out + 1] = f
        end
        f.styles = f.styles + 1
        f.size = f.size + file.size -- the plain files' size; R files are within a few %
    end
    table.sort(out, function(a, b) return a.family:lower() < b.family:lower() end)
    return out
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
