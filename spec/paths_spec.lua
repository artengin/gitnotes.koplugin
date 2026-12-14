local Paths = require("gitnotes/paths")

local function blob(path, size)
    return { path = path, type = "blob", size = size or 1024, sha = "0123abcd" }
end

local function link(path)
    return { path = path, mode = "120000", type = "blob", size = 14, sha = "4567cdef" }
end

local function selectedPaths(selected)
    local result = {}
    for _, entry in ipairs(selected) do
        table.insert(result, entry.path)
    end
    return result
end

describe("paths.select", function()
    it("selects files sorted by path and silently ignores folders and submodules", function()
        local selected, skipped = Paths.select({
            blob("Работа/План.md"),
            { path = "Работа", type = "tree", sha = "1111" },
            blob("img/схема.png"),
            { path = "vendor", type = "commit", sha = "2222" },
        })

        assert.are.same({ blob("img/схема.png"), blob("Работа/План.md") }, selected)
        assert.are.same({}, skipped)
    end)

    it("skips a path that could escape the notes folder or break the file system", function()
        local selected, skipped = Paths.select({
            blob("/etc/x.md"),
            blob("../x.md"),
            blob("a/../b.md"),
            blob("a//b.md"),
            blob("a/"),
            blob("a\\b.md"),
            blob("a\tb.md"),
            blob("a\127b.md"),
            blob("a\0b.md"),
            blob("a/b.md"),
        })

        assert.are.same({ "a/b.md" }, selectedPaths(selected))
        assert.are.same({
            { path = "../x.md", reason = "unsafe" },
            { path = "/etc/x.md", reason = "unsafe" },
            { path = "a\0b.md", reason = "unsafe" },
            { path = "a\tb.md", reason = "unsafe" },
            { path = "a/", reason = "unsafe" },
            { path = "a/../b.md", reason = "unsafe" },
            { path = "a//b.md", reason = "unsafe" },
            { path = "a\\b.md", reason = "unsafe" },
            { path = "a\127b.md", reason = "unsafe" },
        }, skipped)
    end)

    it("skips a symbolic link instead of saving the target path as the file", function()
        local selected, skipped = Paths.select({
            link("img/logo.png"),
            { path = "img/photo.png", mode = "100644", type = "blob", size = 1024, sha = "89ab0123" },
        })

        assert.are.same({ "img/photo.png" }, selectedPaths(selected))
        assert.are.same({ { path = "img/logo.png", reason = "link" } }, skipped)
    end)

    it("skips anything inside a hidden folder or named with a leading dot", function()
        local selected, skipped = Paths.select({
            blob(".obsidian/app.json"),
            blob(".trash/x.md"),
            blob("Работа/.черновик.md"),
            blob("Работа/черновик.md"),
        })

        assert.are.same({ "Работа/черновик.md" }, selectedPaths(selected))
        assert.are.same({
            { path = ".obsidian/app.json", reason = "hidden" },
            { path = ".trash/x.md", reason = "hidden" },
            { path = "Работа/.черновик.md", reason = "hidden" },
        }, skipped)
    end)

    it("skips a name that the FAT memory card cannot hold", function()
        local selected, skipped = Paths.select({
            blob("Вопрос?.md"),
            blob("a:b.png"),
            blob("<x>.md"),
            blob('"q".md'),
            blob("a|b.md"),
            blob("star*.md"),
            blob("Папка /x.md"),
            blob("Папка./x.md"),
            blob("Папка/x.md"),
        })

        assert.are.same({ "Папка/x.md" }, selectedPaths(selected))
        assert.are.same({
            { path = '"q".md', reason = "fat" },
            { path = "<x>.md", reason = "fat" },
            { path = "a:b.png", reason = "fat" },
            { path = "a|b.md", reason = "fat" },
            { path = "star*.md", reason = "fat" },
            { path = "Вопрос?.md", reason = "fat" },
            { path = "Папка /x.md", reason = "fat" },
            { path = "Папка./x.md", reason = "fat" },
        }, skipped)
    end)

    it("skips a path with a file or folder name longer than 255 bytes", function()
        local selected, skipped = Paths.select({
            blob(string.rep("я", 126) .. ".md"),
            blob(string.rep("я", 126) .. "a.md"),
            blob(string.rep("#", 251) .. ".png"),
            blob(string.rep("#", 252) .. ".png"),
            blob(string.rep("a", 255) .. "/x.png"),
            blob(string.rep("b", 256) .. "/x.png"),
            blob("Папка/" .. string.rep("c", 252) .. ".md"),
            blob("Папка/" .. string.rep("d", 253) .. ".md"),
            blob("a/" .. string.rep("l", 255) .. "/x.md"),
            blob("a/" .. string.rep("m", 256) .. "/x.md"),
        })

        assert.are.same({
            string.rep("#", 251) .. ".png",
            "a/" .. string.rep("l", 255) .. "/x.md",
            string.rep("a", 255) .. "/x.png",
            "Папка/" .. string.rep("c", 252) .. ".md",
            string.rep("я", 126) .. ".md",
        }, selectedPaths(selected))
        assert.are.same({
            { path = string.rep("#", 252) .. ".png", reason = "long" },
            { path = "a/" .. string.rep("m", 256) .. "/x.md", reason = "long" },
            { path = string.rep("b", 256) .. "/x.png", reason = "long" },
            { path = "Папка/" .. string.rep("d", 253) .. ".md", reason = "long" },
            { path = string.rep("я", 126) .. "a.md", reason = "long" },
        }, skipped)
    end)

    it("selects notes, pictures and documents in any case and skips other types", function()
        local selected, skipped = Paths.select({
            blob("Note.MD"),
            blob("img.png"),
            blob("photo.JPG"),
            blob("photo.jpeg"),
            blob("anim.gif"),
            blob("pic.webp"),
            blob("drawing.svg"),
            blob("paper.pdf"),
            blob("book.epub"),
            blob("book.fb2"),
            blob("scan.djvu"),
            blob("doc.docx"),
            blob("page.html"),
            blob("page.xhtml"),
            blob("script.py"),
            blob("data.json"),
            blob("README"),
        })

        assert.are.same({
            "Note.MD",
            "anim.gif",
            "book.epub",
            "book.fb2",
            "doc.docx",
            "drawing.svg",
            "img.png",
            "page.html",
            "page.xhtml",
            "paper.pdf",
            "photo.JPG",
            "photo.jpeg",
            "pic.webp",
            "scan.djvu",
        }, selectedPaths(selected))
        assert.are.same({
            { path = "README", reason = "extension" },
            { path = "data.json", reason = "extension" },
            { path = "script.py", reason = "extension" },
        }, skipped)
    end)

    it("skips Excalidraw drawings but keeps a note that only mentions Excalidraw", function()
        local selected, skipped = Paths.select({
            blob("Drawing 2024.excalidraw.md"),
            blob("Excalidraw/Схема.Excalidraw.md"),
            blob("excalidraw.md"),
        })

        assert.are.same({ "excalidraw.md" }, selectedPaths(selected))
        assert.are.same({
            { path = "Drawing 2024.excalidraw.md", reason = "excalidraw" },
            { path = "Excalidraw/Схема.Excalidraw.md", reason = "excalidraw" },
        }, skipped)
    end)

    it("skips a file larger than 100 MB and keeps one of exactly 100 MB", function()
        local selected, skipped = Paths.select({
            blob("big.pdf", 104857601),
            blob("limit.pdf", 104857600),
        })

        assert.are.same({ "limit.pdf" }, selectedPaths(selected))
        assert.are.same({ { path = "big.pdf", reason = "size" } }, skipped)
    end)

    it("keeps an HTML file next to a note with the same name", function()
        local selected, skipped = Paths.select({
            blob("Работа/План.html"),
            blob("Работа/План.md"),
        })

        assert.are.same({ "Работа/План.html", "Работа/План.md" }, selectedPaths(selected))
        assert.are.same({}, skipped)
    end)

    it("keeps the first by path of notes whose names differ only in Latin case, whatever the input order", function()
        local selected, skipped = Paths.select({
            blob("note.md"),
            blob("NOTE.md"),
            blob("Note.md"),
        })

        assert.are.same({ "NOTE.md" }, selectedPaths(selected))
        assert.are.same({
            { path = "Note.md", reason = "conflict" },
            { path = "note.md", reason = "conflict" },
        }, skipped)
    end)

    it("compares Cyrillic names without case, the letter Ё included", function()
        local selected, skipped = Paths.select({
            blob("план.md"),
            blob("План.md"),
            blob("ярлык.png"),
            blob("Ярлык.png"),
            blob("ёж.png"),
            blob("Ёж.png"),
        })

        assert.are.same({ "Ёж.png", "План.md", "Ярлык.png" }, selectedPaths(selected))
        assert.are.same({
            { path = "план.md", reason = "conflict" },
            { path = "ярлык.png", reason = "conflict" },
            { path = "ёж.png", reason = "conflict" },
        }, skipped)
    end)

    it("compares names in other alphabets byte by byte", function()
        local selected, skipped = Paths.select({
            blob("Αλφα.md"),
            blob("αλφα.md"),
        })

        assert.are.same({ "Αλφα.md", "αλφα.md" }, selectedPaths(selected))
        assert.are.same({}, skipped)
    end)

    it("keeps files with different names in folders that differ only in case", function()
        local selected, skipped = Paths.select({
            blob("Work/a.md"),
            blob("work/b.md"),
        })

        assert.are.same({ "Work/a.md", "work/b.md" }, selectedPaths(selected))
        assert.are.same({}, skipped)
    end)

    it("skips a file whose name matches another one in a folder that differs only in case", function()
        local selected, skipped = Paths.select({
            blob("work/A.md"),
            blob("Work/a.md"),
        })

        assert.are.same({ "Work/a.md" }, selectedPaths(selected))
        assert.are.same({ { path = "work/A.md", reason = "conflict" } }, skipped)
    end)

    it("keeps a note with the number sign next to one with the fullwidth number sign", function()
        local selected, skipped = Paths.select({
            blob("C\239\188\131.md"),
            blob("C#.md"),
        })

        assert.are.same({ "C#.md", "C\239\188\131.md" }, selectedPaths(selected))
        assert.are.same({}, skipped)
    end)

    it("gives the first broken rule as the reason", function()
        local _, skipped = Paths.select({
            blob("../.x.md"),
            link("../l.md"),
            link(".obsidian/l.md"),
            blob(".obsidian/a?.md"),
            blob(string.rep("я", 130) .. "?.md"),
            blob(string.rep("я", 130) .. ".py"),
            blob("a?.py"),
            blob("x.py", 209715200),
            blob("d.excalidraw.md", 209715200),
        })

        assert.are.same({
            { path = "../.x.md", reason = "unsafe" },
            { path = "../l.md", reason = "unsafe" },
            { path = ".obsidian/a?.md", reason = "hidden" },
            { path = ".obsidian/l.md", reason = "link" },
            { path = "a?.py", reason = "fat" },
            { path = "d.excalidraw.md", reason = "excalidraw" },
            { path = "x.py", reason = "extension" },
            { path = string.rep("я", 130) .. ".py", reason = "long" },
            { path = string.rep("я", 130) .. "?.md", reason = "fat" },
        }, skipped)
    end)

    it("gives the broken rule rather than conflict to a file whose name is taken", function()
        local selected, skipped = Paths.select({
            blob("Note.md"),
            blob("note.md", 104857601),
        })

        assert.are.same({ "Note.md" }, selectedPaths(selected))
        assert.are.same({ { path = "note.md", reason = "size" } }, skipped)
    end)

    it("lets a skipped file leave its name to another one", function()
        local selected, skipped = Paths.select({
            blob("План.md", 104857601),
            blob("план.md"),
        })

        assert.are.same({ "план.md" }, selectedPaths(selected))
        assert.are.same({ { path = "План.md", reason = "size" } }, skipped)
    end)
end)
