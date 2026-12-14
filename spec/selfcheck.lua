-- Run from the repo root: luajit spec/selfcheck.lua
package.path = "./?.lua;" .. package.path
local C = require("fontstore_catalog")
assert(C.dirName("Noto Sans JP") == "notosansjp")
assert(C.dirName("42dot Sans") == "42dotsans")
assert(C.safeName("M PLUS 1p") == "M PLUS 1p")
assert(C.safeName("Foo: Bar/Baz") == "Foo BarBaz")
local fonts = {
    { family = "Lora", category = "serif", weights = { 400, 700 }, styles = { "normal", "italic" } },
    { family = "Inter", category = "sans-serif", weights = { 400 }, styles = { "normal" } },
}
assert(#C.byCategory(fonts, "serif") == 1)
assert(C.search(fonts, "LO")[1].family == "Lora")
assert(#C.search(fonts, "zzz") == 0)
assert(#C.search(fonts, "(") == 0, "plain find, no pattern errors")
local files, total = C.fontFiles({
    { type = "file", name = "Lora[wght].ttf", size = 300000, download_url = "u1" },
    { type = "file", name = "METADATA.pb", size = 10, download_url = "u2" },
    { type = "dir", name = "static.ttf" },
    { type = "file", name = "X.OTF", size = 1, download_url = "u3" },
})
assert(#files == 2 and total == 300001)
assert(C.humanSize(2 * 1024 * 1024) == "2.0 MB" and C.humanSize(1500) == "2 KB")
assert(C.describe(fonts[1]) == "2 weights, italic + normal")
assert(C.describe(fonts[2]) == "1 weight, normal")
print("google ok")

-- Nico Verbruggen's collection grouping
assert(C.nvFamily("NV_Publica_Wide-Bold.ttf") == "NV Publica Wide")
assert(C.nvFamily("Libron-BoldItalic.ttf") == "Libron")
local nv = C.groupNV({
    { type = "file", name = "NV_Bitter-Regular.ttf", size = 10, download_url = "a" },
    { type = "file", name = "Libron-Bold.ttf", size = 5, download_url = "b" },
    { type = "file", name = "NV_Bitter-Bold.ttf", size = 20, download_url = "c" },
    { type = "file", name = "README.md", size = 1, download_url = "d" },
}, "Core collection", "core")
assert(#nv == 2 and nv[1].family == "Libron R" and nv[2].family == "NV Bitter R")
assert(nv[2].legacy == "NV Bitter" and nv[2].prefix == "NV_Bitter_R-" and nv[2].zip == "core")
assert(nv[2].styles == 2 and nv[2].size == 30 and nv[2].collection == "Core collection")
assert(C.wantEntry("NV_Bitter_R-Bold.ttf", "NV_Bitter_R-"))
assert(not C.wantEntry("NV_Bitter_Rx-Bold.ttf", "NV_Bitter_R-"))
assert(not C.wantEntry("NV_Charis_R-Bold.ttf", "NV_Bitter_R-"))
assert(not C.wantEntry("LICENSE.txt", nil) and C.wantEntry("A.ttf", nil) and not C.wantEntry(".A.ttf", nil))
assert(C.releaseAsset({ assets = { { name = "relaxed-core-fonts.zip", browser_download_url = "u", size = 5 } } },
    "relaxed-core-fonts.zip").url == "u")
print("nv ok")

-- `_` is gettext in main.lua: a loop variable named `_` shadows it and crashes the menu (v1.1.0 bug).
for line_no, line in io.lines("main.lua") and (function()
    local n, it = 0, io.lines("main.lua")
    return function() local l = it(); if l then n = n + 1; return n, l end end
end)() do
    assert(not line:match("for%s+_%s*,"), "main.lua:" .. line_no .. " shadows gettext `_`")
end
print("gettext ok")

-- His own typefaces from GitHub releases
local own = C.ownFromRelease(C.NV_OWN[1], { tag_name = "v0.26", assets = {
    { name = "Amaron.zip", browser_download_url = "plain", size = 484000 },
    { name = "Amaron_R.zip", browser_download_url = "r", size = 1 },
} })
assert(own and own.zip_url == "r" and own.version == "v0.26" and own.family == "Amaron R" and own.legacy == "Amaron")
assert(C.ownFromRelease(C.NV_OWN[1], { assets = {} }) == nil)
assert(C.ownFromRelease(C.NV_OWN[1], nil) == nil)
assert(C.isFontFile("A-Bold.TTF") and not C.isFontFile("LICENSE.txt"))
print("own ok")
