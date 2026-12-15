local Prepare = require("gitnotes/prepare")
local Vault = require("gitnotes/vault")

local PREFIX = "../../notes/"
local PATHS = { "Index.md", "Work/Plan.md", "Work/Tasks.md", "img/a.png", "doc.pdf", "C# notes.md" }

local function note(text, from, paths)
    return Prepare.note(text, from or "Index.md", Vault.new(paths or PATHS, string.lower), PREFIX)
end

describe("prepare.note", function()
    it("turns a wiki link to a note into a Markdown link with the target name as the text", function()
        assert.are.equal("see [Plan](<Work/Plan.md>) now", note("see [[Plan]] now"))
    end)

    it("takes the text of a wiki link from its alias", function()
        assert.are.equal("[my plan](<Work/Plan.md>)", note("[[Plan|my plan]]"))
    end)

    it("builds the text without an alias from the parts of the target between hash signs", function()
        assert.are.equal("[Work/Plan](<Work/Plan.md>)", note("[[Work/Plan]]"))
        assert.are.equal("[Plan > Goals](<Work/Plan.md>)", note("[[Plan#Goals]]"))
        assert.are.equal("[Plan > ^abc](<Work/Plan.md>)", note("[[Plan##^abc#]]"))
        assert.are.equal("[Goals](<Tasks.md>)", note("[[#Goals]]", "Work/Tasks.md"))
        assert.are.equal("[Goals](<Tasks.md>)", note("[[# Goals]]", "Work/Tasks.md"))
    end)

    it("writes the address from the file of the note with spaces and other letters as they are", function()
        local paths = { "Work/Plan.md", "Work/My plan é.md" }

        assert.are.equal("[Plan](<Plan.md>)", note("[[Plan]]", "Work/Tasks.md", paths))
        assert.are.equal("[Plan](<../Work/Plan.md>)", note("[[Plan]]", "Notes/Index.md", paths))
        assert.are.equal("[My plan é](<Work/My plan é.md>)", note("[[My plan é]]", "Index.md", paths))
    end)

    it("leaves the text of the link when the target is not in the vault", function()
        assert.are.equal("see Missing and see.", note("see [[Missing]] and [[Missing|see]]."))
        assert.are.equal("script.py", note("[[script.py]]"))
        assert.are.equal("Missing > Goals", note("[[Missing#Goals]]"))
    end)

    it("ends an address with a hash sign with a question mark and searches a name only up to the hash", function()
        local paths = { "C# notes.md", "C#/Intro.md" }

        assert.are.equal("[Intro](<C#/Intro.md?>)", note("[[Intro]]", "Index.md", paths))
        assert.are.equal("[Goals](<C# notes.md?>)", note("[[#Goals]]", "C# notes.md", paths))
        assert.are.equal("[Intro](<Intro.md>)", note("[[Intro]]", "C#/Tasks.md", paths))
        assert.are.equal("C >  notes", note("[[C# notes]]", "Index.md", paths))
    end)

    it("trims the target and the alias and drops a backslash before the bar as in a table", function()
        assert.are.equal("[Plan](<Work/Plan.md>)", note("[[ Plan ]]"))
        assert.are.equal("[my plan](<Work/Plan.md>)", note("[[ Plan | my plan ]]"))
        assert.are.equal("| [my plan](<Work/Plan.md>) |", note("| [[Plan\\|my plan]] |"))
        assert.are.equal("[my plan](<Work/Plan.md>)", note("[[Plan \\ |my plan]]"))
    end)

    it("searches a target with no-break spaces as if they were spaces", function()
        local paths = { "Work/My plan é.md" }

        assert.are.equal("[plan](<Work/My plan é.md>)", note("[[My\194\160plan é\194\160|plan]]", "Index.md", paths))
    end)

    it("links a file that is not a note as a file", function()
        assert.are.equal("[doc.pdf](<doc.pdf>) [a.png](<img/a.png>)", note("[[doc.pdf]] [[a.png]]"))
    end)

    it("shows an embedded picture from the folder of notes", function()
        assert.are.equal('see <span><img src="../../notes/img/a.png"/></span> here', note("see ![[a.png]] here"))
        assert.are.equal('<span><img src="../../notes/img/a.png"/></span>', note("![[img/a.png|diagram]]"))
    end)

    it("wraps a picture in a span also alone on a line and rewrites the next line as usual", function()
        assert.are.equal(
            '<span><img src="../../notes/img/a.png"/></span>\nThe route is in [Plan](<Work/Plan.md>), **see it**.',
            note("![[a.png]]\nThe route is in [[Plan]], **see it**.")
        )
        assert.are.equal(
            '- step\n- <span><img src="../../notes/img/a.png"/></span>\n  photo of [Plan](<Work/Plan.md>)',
            note("- step\n- ![[a.png]]\n  photo of [[Plan]]")
        )
    end)

    it("gives an embedded picture the width from a number in the alias and never the height", function()
        assert.are.equal('<span><img src="../../notes/img/a.png" width="300"/></span>', note("![[a.png|300]]"))
        assert.are.equal('<span><img src="../../notes/img/a.png" width="300"/></span>', note("![[a.png|300x200]]"))
        assert.are.equal('<span><img src="../../notes/img/a.png"/></span>', note("![[a.png|300px]]"))
    end)

    it("knows every picture type in any case of the extension", function()
        local paths = { "p.png", "j.JPG", "e.jpeg", "g.Gif", "w.webp", "s.svg" }

        for _, path in ipairs(paths) do
            local picture = '<span><img src="../../notes/' .. path .. '"/></span>'

            assert.are.equal(picture, note("![[" .. path .. "]]", "Index.md", paths))
        end
    end)

    it("escapes the ampersand and the quote in the address of a picture", function()
        local paths = { "R&D.png", 'say "hi".png' }

        assert.are.equal(
            '<span><img src="../../notes/R&amp;D.png"/></span> '
                .. '<span><img src="../../notes/say &quot;hi&quot;.png"/></span>',
            note('![[R&D.png]] ![[say "hi".png]]', "Index.md", paths)
        )
    end)

    it("links an embedded note or file that is not a picture instead of showing its content", function()
        assert.are.equal(
            "[Plan](<Work/Plan.md>) [doc.pdf](<doc.pdf>) [x.canvas](<x.canvas>) Missing",
            note(
                "![[Plan]] ![[doc.pdf]] ![[x.canvas]] ![[Missing]]",
                "Index.md",
                { "Work/Plan.md", "doc.pdf", "x.canvas" }
            )
        )
    end)

    it("leaves the text of an embedded picture that is not in the vault", function()
        assert.are.equal("b.png and 300", note("![[b.png]] and ![[b.png|300]]"))
    end)

    it("ends a wiki link at the first closing brackets on the same line after at least one character", function()
        assert.are.equal("[[Plan\nPlan]] [[Plan", note("[[Plan\nPlan]] [[Plan"))
        assert.are.equal("[[]] ]", note("[[]] [[ ] ]]"))
        assert.are.equal("[Plan](<Work/Plan.md>)]x", note("[[Plan]]]x"))
    end)

    it("does not take opening brackets for a wiki link when another one opens before the closing ones", function()
        assert.are.equal("[[Index [Plan](<Work/Plan.md>)", note("[[Index [[Plan]]"))
        assert.are.equal('[[a <span><img src="../../notes/img/a.png"/></span> b]]', note("[[a ![[a.png]] b]]"))
    end)

    it("leaves escaped brackets as they are", function()
        assert.are.equal("\\[\\[Plan]] \\[[Plan]] [\\[Plan]]", note("\\[\\[Plan]] \\[[Plan]] [\\[Plan]]"))
        assert.are.equal("\\\\[Plan](<Work/Plan.md>)", note("\\\\[[Plan]]"))
    end)

    it("leaves wiki links in inline code with any number of backticks", function()
        assert.are.equal("`[[Plan]]` [Plan](<Work/Plan.md>)", note("`[[Plan]]` [[Plan]]"))
        assert.are.equal("``a ` [[Plan]]`` x", note("``a ` [[Plan]]`` x"))
        assert.are.equal("```a``[[Plan]]``` x", note("```a``[[Plan]]``` x"))
        assert.are.equal("`a`` [[Plan]]` x", note("`a`` [[Plan]]` x"))
    end)

    it("takes backticks without a closing run of the same length as text", function()
        assert.are.equal("``a` [Plan](<Work/Plan.md>)", note("``a` [[Plan]]"))
        assert.are.equal("\\`a [Plan](<Work/Plan.md>)`", note("\\`a [[Plan]]`"))
    end)

    it("leaves wiki links in a fenced code block closed by a fence of the same kind and not shorter", function()
        assert.are.equal("```\n[[Plan]]\n```\n[Plan](<Work/Plan.md>)", note("```\n[[Plan]]\n```\n[[Plan]]"))
        assert.are.equal(
            "~~~~\n[[Plan]]\n~~~\n```\n[[Plan]]\n~~~~~\n[Plan](<Work/Plan.md>)",
            note("~~~~\n[[Plan]]\n~~~\n```\n[[Plan]]\n~~~~~\n[[Plan]]")
        )
        assert.are.equal(
            "   ````js\n[[Plan]]\n   ````  \r\n[Plan](<Work/Plan.md>)\r\n",
            note("   ````js\n[[Plan]]\n   ````  \r\n[[Plan]]\r\n")
        )
    end)

    it("does not close a fenced code block with a fence of the other kind", function()
        assert.are.equal(
            "~~~\n[[Plan]]\n````\n[[Plan]]\n~~~\n[Plan](<Work/Plan.md>)",
            note("~~~\n[[Plan]]\n````\n[[Plan]]\n~~~\n[[Plan]]")
        )
    end)

    it("keeps a fenced code block open to the end when nothing closes it", function()
        assert.are.equal("```\n[[Plan]]\n``` x\n\n[[Plan]]", note("```\n[[Plan]]\n``` x\n\n[[Plan]]"))
    end)

    it("does not take a line for a fence when it is indented by four spaces or its backticks go on", function()
        assert.are.equal(
            "Text\n    ```\n[Plan](<Work/Plan.md>)\n```a`b``` [Plan](<Work/Plan.md>)",
            note("Text\n    ```\n[[Plan]]\n```a`b``` [[Plan]]")
        )
    end)

    it("rewrites wiki links in quotes and callouts", function()
        assert.are.equal(
            "> [!note] [Plan](<Work/Plan.md>)\n> see [Plan](<Work/Plan.md>)\n>> [Plan](<Work/Plan.md>)",
            note("> [!note] [[Plan]]\n> see [[Plan]]\n>> [[Plan]]")
        )
    end)

    it("leaves wiki links in a fenced code block inside a quote until the fence or the quote ends", function()
        assert.are.equal(
            "> ```\n> [[Plan]]\n> ```\n> [Plan](<Work/Plan.md>)",
            note("> ```\n> [[Plan]]\n> ```\n> [[Plan]]")
        )
        assert.are.equal(">  > ~~~\n> > [[Plan]]\n> [Plan](<Work/Plan.md>)", note(">  > ~~~\n> > [[Plan]]\n> [[Plan]]"))
    end)

    it("does not close a fenced code block with a fence inside a quote", function()
        assert.are.equal("```\n> ```\n[[Plan]]\n```\n", note("```\n> ```\n[[Plan]]\n```\n"))
    end)

    it("leaves wiki links in a block indented by four spaces or a tab after an empty line", function()
        assert.are.equal("    [[Plan]]\n", note("    [[Plan]]\n"))
        assert.are.equal("Text\n\n    [[Plan]]\n \t\n  \t[[Plan]]\n", note("Text\n\n    [[Plan]]\n \t\n  \t[[Plan]]\n"))
        assert.are.equal("Text\n\n    a\n    [[Plan]]", note("Text\n\n    a\n    [[Plan]]"))
        assert.are.equal(
            "Text\n \n    a\n[Plan](<Work/Plan.md>)\n    [Plan](<Work/Plan.md>)",
            note("Text\n \n    a\n[[Plan]]\n    [[Plan]]")
        )
    end)

    it("rewrites wiki links in an indented line right after a paragraph or inside a list item", function()
        assert.are.equal("Text\n    [Plan](<Work/Plan.md>)", note("Text\n    [[Plan]]"))
        assert.are.equal("- a\n\n    [Plan](<Work/Plan.md>)", note("- a\n\n    [[Plan]]"))
        assert.are.equal("  * a\n\n\t[Plan](<Work/Plan.md>)", note("  * a\n\n\t[[Plan]]"))
        assert.are.equal("+\n\n    [Plan](<Work/Plan.md>)", note("+\n\n    [[Plan]]"))
        assert.are.equal("12) a\n\n    [Plan](<Work/Plan.md>)", note("12) a\n\n    [[Plan]]"))
        assert.are.equal("- a\n  b\n\n    [Plan](<Work/Plan.md>)", note("- a\n  b\n\n    [[Plan]]"))
        assert.are.equal("1. a\n\n    [Plan](<Work/Plan.md>)", note("1. a\n\n    [[Plan]]"))
    end)

    it("takes an indented line for code again once a paragraph ends the list", function()
        assert.are.equal("- a\n\nText\n\n    [[Plan]]", note("- a\n\nText\n\n    [[Plan]]"))
        assert.are.equal("-a\n\n    [[Plan]]", note("-a\n\n    [[Plan]]"))
    end)

    it("returns a note without wiki links byte for byte and keeps the line endings around them", function()
        local text = "# Title\r\n\r\n> [!tip] [link](Plan.md) ![x](a.png) [a] [b]\r\n- `code` and \\[ é ∆ 😀\r\n\r\n"
            .. "    indented\r\n```\r\n[[Plan]]\r\n```\r\n[ [Plan]] [[Plan] ]\tend"

        assert.are.equal(text, note(text))
        assert.are.equal("", note(""))
        assert.are.equal("a\r\n[Plan](<Work/Plan.md>)\r\n\r\nb", note("a\r\n[[Plan]]\r\n\r\nb"))
    end)

    it("links a heading or a block of another note to the start of that note", function()
        assert.are.equal("[goals](<Work/Plan.md>)", note("[[Plan#Goals|goals]]"))
        assert.are.equal("[block](<Work/Plan.md>)", note("[[Plan#^abc|block]]"))
        assert.are.equal("[goals](<Plan.md>)", note("[[Plan#Goals#Q1|goals]]", "Work/Tasks.md"))
    end)

    it("links a heading of the same note to the note itself", function()
        assert.are.equal("[goals](<Tasks.md>)", note("[[#Goals|goals]]", "Work/Tasks.md"))
    end)
end)
