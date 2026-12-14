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
print("ok")
