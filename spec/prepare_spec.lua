local Prepare = require("gitnotes/prepare")
local Vault = require("gitnotes/vault")

local PREFIX = "../../notes/"
local PATHS = { "Index.md", "Work/Plan.md", "Work/Tasks.md", "img/a.png", "doc.pdf", "C# notes.md" }

local function note(text, from, paths)
    return Prepare.note(text, from or "Index.md", Vault.new(paths or PATHS, string.lower), PREFIX, string.lower)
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
        assert.are.equal("[Plan > Goals](<Work/Plan.md?pos=#goals>)", note("[[Plan#Goals]]"))
        assert.are.equal("[Plan > ^abc](<Work/Plan.md>)", note("[[Plan##^abc#]]"))
        assert.are.equal('<a href="#goals">Goals</a>', note("[[#Goals]]", "Work/Tasks.md"))
        assert.are.equal('<a href="#goals">Goals</a>', note("[[# Goals]]", "Work/Tasks.md"))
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
        assert.are.equal("[^abc](<C# notes.md?>)", note("[[#^abc]]", "C# notes.md", paths))
        assert.are.equal("[Goals](<C#/Intro.md?pos=#goals>)", note("[[Intro#Goals|Goals]]", "Index.md", paths))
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

    it("returns a note without links and headings byte for byte and keeps the line endings around them", function()
        local text = "#tag Title\r\n\r\n> [!tip] [a] [b] [^1] [c] (d)\r\n- [ ] `code` and \\[ é ∆ 😀\r\n\r\n"
            .. "    indented\r\n```\r\n[[Plan]]\r\n```\r\n[ [Plan]] [[Plan] ]\tend"

        assert.are.equal(text, note(text))
        assert.are.equal("", note(""))
        assert.are.equal("a\r\n[Plan](<Work/Plan.md>)\r\n\r\nb", note("a\r\n[[Plan]]\r\n\r\nb"))
    end)

    it("links a heading of another note through the id of its last part and a block to the start", function()
        assert.are.equal("[goals](<Work/Plan.md?pos=#goals-here>)", note("[[Plan#Goals here|goals]]"))
        assert.are.equal("[block](<Work/Plan.md>)", note("[[Plan#^abc|block]]"))
        assert.are.equal("[q1](<Plan.md?pos=#q1>)", note("[[Plan#Goals#Q1|q1]]", "Work/Tasks.md"))
        assert.are.equal("[Plan](<Work/Plan.md>)", note("[[Plan#|Plan]]"))
    end)

    it("links a heading of the same note with an HTML link to its id", function()
        assert.are.equal('see <a href="#-features">goals</a>.', note("see [[#🚀 Features|goals]].", "Work/Tasks.md"))
        assert.are.equal("Goals", note("[[#Goals]]", "Work/Missing.md"))
    end)

    it("gives a heading an id before its text, after up to three spaces and without the closing hash signs", function()
        assert.are.equal('## <a id="goals"></a>Goals\n', note("## Goals\n"))
        assert.are.equal('   #\t<a id="goals"></a>Goals ##  \r\n', note("   #\tGoals ##  \r\n"))
        assert.are.equal('###### <a id="goals"></a>Goals#', note("###### Goals#"))
        assert.are.equal('# <a id="see-plan"></a>See [Plan](<Work/Plan.md>)', note("# See [[Plan]]"))
    end)

    it("builds the id from the lowered text without ASCII punctuation, signs and emoji, - for spaces", function()
        assert.are.equal('# <a id="ab-é-b_c---d"></a>Ab é, B_c - D!', note("# Ab é, B_c - D!"))
        assert.are.equal(
            '# <a id="abcdefghi"></a>a«b»—c→d✅e、f❤️g😀h\194\160i',
            note("# a«b»—c→d✅e、f❤️g😀h\194\160i")
        )
        assert.are.equal('# <a id="goals"></a>**Goals**', note("# **Goals**"))
        assert.are.equal('# <a id="code-here"></a>`code` here', note("# `code` here"))
        assert.are.equal('# <a id="-features"></a>🚀 Features', note("# 🚀 Features"))
        assert.are.equal('# <a id="c-notes"></a>C# notes', note("# C# notes"))
        assert.are.equal('# <a id="αβ-γ"></a>αβ γ', note("# αβ γ"))
    end)

    it("drops from the id exactly the five ranges of signs and emoji", function()
        local kept = "\194\159\195\128\225\191\191\226\176\128\227\129\128\239\184\142\240\158\191\191\240\159\172\128"
        local dropped = "\194\160\194\191\226\128\128\226\175\191\227\128\128\227\128\191\239\184\143"
            .. "\240\159\128\128\240\159\171\191"

        assert.are.equal(
            '# <a id="a' .. kept .. 'b"></a>a' .. kept .. dropped .. "b",
            note("# a" .. kept .. dropped .. "b")
        )
    end)

    it("lowers the id with the given function", function()
        local function lower(text)
            return (string.lower(text):gsub("É", "é"))
        end

        assert.are.equal(
            '# <a id="école"></a>École',
            Prepare.note("# École", "Index.md", Vault.new({}, lower), PREFIX, lower)
        )
    end)

    it("gives repeated ids of one note the suffixes -1, -2 and so on", function()
        assert.are.equal(
            '# <a id="goals"></a>Goals\n## <a id="goals-1"></a>Goals\n'
                .. '# <a id="goals-1-1"></a>Goals 1\n# <a id="goals-2"></a>Goals',
            note("# Goals\n## Goals\n# Goals 1\n# Goals")
        )
        assert.are.equal('# <a id="goals"></a>Goals', note("# Goals"))
    end)

    it("gives no id to a heading in code, a tag without a space, an empty heading or seven hash signs", function()
        local text = "```\n# Goals\n```\n\n    # Goals\n#Goals\n#\n## \n### ###\n####### Goals\n    # Goals"

        assert.are.equal(text, note(text))
    end)

    it("gives an id to a one-line paragraph underlined with equal signs or dashes", function()
        assert.are.equal('<a id="goals"></a>Goals\n===\n', note("Goals\n===\n"))
        assert.are.equal(
            'Text\n\n  <a id="see-plan"></a>See [Plan](<Work/Plan.md>)\r\n   -  \r\n',
            note("Text\n\n  See [[Plan]]\r\n   -  \r\n")
        )
        assert.are.equal(
            '<a id="goals"></a>Goals\n===\n\n<a id="goals-1"></a>Goals\n---',
            note("Goals\n===\n\nGoals\n---")
        )
    end)

    it("gives no id to a longer paragraph, a list item, a quote or a line over a broken underline", function()
        local text = "a\nb\n===\n\na\n    ===\n\na\n= =\n\n- a\n---\n\n> a\n---\n\n```\na\n```\n---\n\na\n```\n---"

        assert.are.equal(text, note(text))
        assert.are.equal('# <a id="a"></a>A\n---', note("# A\n---"))
        assert.are.equal("\n---\na\n\n\n---", note("\n---\na\n\n\n---"))
    end)

    it("gives no id but rewrites links in the front matter and starts a paragraph after it", function()
        assert.are.equal("---\n# x\ntitle: x\n...\n", note("---\n# x\ntitle: x\n...\n"))
        assert.are.equal('---\ntitle: x\n---\n<a id="goals"></a>Goals\n===', note("---\ntitle: x\n---\nGoals\n==="))
        assert.are.equal('---\n\n<a id="goals"></a>Goals\n===', note("---\n\nGoals\n==="))
        assert.are.equal('----\n# <a id="a"></a>A\n---', note("----\n# A\n---"))
        assert.are.equal("---\ntitle: [Plan](<Work/Plan.md>)\n---", note("---\ntitle: [[Plan]]\n---"))
    end)

    it("rewrites a Markdown link to a file of the vault into the address of the found file", function()
        local paths = { "Index.md", "Work/Plan.md", "Work/Tasks.md", "My plan é.md", "doc.pdf" }

        assert.are.equal("see [the plan](<Work/Plan.md>) now", note("see [the plan](Plan.md) now", "Index.md", paths))
        assert.are.equal("[t](<Plan.md>)", note("[t](./Plan.md)", "Work/Tasks.md", paths))
        assert.are.equal("[t](<../Index.md>)", note("[t](../Index)", "Work/Tasks.md", paths))
        assert.are.equal("[t](<../My plan é.md>)", note("[t](<../My plan é.md>)", "Work/Tasks.md", paths))
        assert.are.equal("[t](<My plan é.md>)", note("[t](My%20plan%20%C3%A9.md)", "Index.md", paths))
        assert.are.equal("[**t** [1]](<doc.pdf>)", note("[**t** [1]]( doc.pdf\t)", "Index.md", paths))
    end)

    it("links a heading of another note from the anchor decoded and turned into an id", function()
        assert.are.equal("[t](<Work/Plan.md?pos=#goals-here>)", note("[t](Plan.md#Goals%20here)"))
        assert.are.equal("[t](<Work/Plan.md?pos=#été>)", note("[t](Plan.md#%C3%A9t%C3%A9)"))
        assert.are.equal("[t](<Work/Plan.md>) [t](<Work/Plan.md>)", note("[t](Plan.md#^abc) [t](Plan.md#)"))
    end)

    it("links a heading of the same note with an HTML link to its id and an empty anchor to the note", function()
        assert.are.equal('see <a href="#goals-here">the goals</a>.', note("see [the goals](#Goals%20Here)."))
        assert.are.equal("[top](<Tasks.md>)", note("[top](#)", "Work/Tasks.md"))
    end)

    it("leaves the text of a Markdown link to a file that is not in the vault", function()
        assert.are.equal("see t and **u**.", note("see [t](Missing.md) and [**u**](script.py#x)."))
    end)

    it("ends the address of a Markdown link with a hash sign with a question mark or the heading", function()
        local paths = { "C#/Intro.md" }

        assert.are.equal("[t](<C#/Intro.md?>)", note("[t](Intro.md)", "Index.md", paths))
        assert.are.equal("[t](<C#/Intro.md?pos=#goals>)", note("[t](Intro.md#Goals)", "Index.md", paths))
    end)

    it("drops the title of a Markdown link", function()
        assert.are.equal(
            "[a](<Work/Plan.md>) [b](<Work/Plan.md>) [c](<Work/Plan.md>) [d](<Work/Plan.md>)",
            note([=[[a](Plan.md "x") [b](Plan.md 'y') [c](Plan.md (z)) [d](<Plan.md> "w")]=])
        )
    end)

    it("leaves brackets that do not make a Markdown link as they are", function()
        local text =
            '[t] (Plan.md) [t](Plan.md [t](Plan .md) [t](Plan.md x) [t](Plan.md "x) [t](<Plan.md) [t]\n(Plan.md)'

        assert.are.equal(text, note(text))
        assert.are.equal("[a [b](<Work/Plan.md>)", note("[a [b](Plan.md)"))
        assert.are.equal("t)", note("[t](Plan(1).md))"))
        assert.are.equal("t", note("[t](a\\)b)"))
        assert.are.equal('[t](<Plan.md>"w")', note('[t](<Plan.md>"w")'))
    end)

    it("leaves a link with any scheme as it is and keeps only the text of obsidian:, file: and javascript:", function()
        local text =
            "[a](https://x.org/a_(b)) [b](mailto:a@b.org) [c](<tel:+1 2> 'x') [d](x-y.z+1:Plan.md) <https://x.org>"

        assert.are.equal(text, note(text))
        assert.are.equal("a b c", note("[a](obsidian://open?file=Plan) [b](FILE:///Plan.md) [c](javascript:alert(1))"))
    end)

    it("rewrites the address of a link definition to a file of the vault and leaves other definitions", function()
        assert.are.equal("[plan]: <Work/Plan.md>\n", note("[plan]: Plan.md\n"))
        assert.are.equal(
            '  [Plan]:\t<Work/Plan.md?pos=#goals-here> "Plan"\r\n',
            note('  [Plan]:\t<Plan.md#Goals%20here> "Plan"\r\n')
        )
        assert.are.equal("[a]: <Work/Plan.md> 'x'\n[b]: <Work/Plan.md> (y)", note("[a]: Plan 'x'\n[b]: Plan (y)"))

        local text = "[m]: Missing.md '[[Plan]]'\n[x]: https://x.org\n[^1]: Plan\n[s]: #Goals\n[e]: <>\n    [c]: Plan"

        assert.are.equal(text, note(text))
    end)

    it("takes a line that only looks like a link definition for text", function()
        assert.are.equal("[a]: Plan [Plan](<Work/Plan.md>)", note("[a]: Plan [[Plan]]"))
    end)

    it("shows a Markdown picture of the vault as an embedded one, with the width after a bar in the text", function()
        assert.are.equal(
            '<span><img src="../../notes/img/a.png"/></span> <span><img src="../../notes/img/a.png"/></span>',
            note("![alt](img/a.png) ![](a.png)")
        )
        assert.are.equal(
            '<span><img src="../../notes/img/a.png" width="300"/></span> '
                .. '<span><img src="../../notes/img/a.png" width="300"/></span> '
                .. '<span><img src="../../notes/img/a.png"/></span>',
            note('![a|300](img/a.png "t") ![a|300x200](<img/a.png>) ![a|big](img/a.png)')
        )
    end)

    it("leaves the text of a missing Markdown picture and links a file that is not a picture", function()
        assert.are.equal("diagram d [doc](<doc.pdf>)", note("![diagram](b.png) ![d|300](b.png) ![doc](doc.pdf)"))
    end)

    it("turns an outside picture into a link with the text or the address and drops a dead one", function()
        assert.are.equal('[alt](https://x.org/a.png "t")', note('![alt](https://x.org/a.png "t")'))
        assert.are.equal("[https://x.org/a.png](<https://x.org/a.png>)", note("![](<https://x.org/a.png>)"))
        assert.are.equal("x", note("![x](file:///a.png)"))
    end)

    it("keeps only pictures and text inside the text of a link", function()
        assert.are.equal("[build](https://x.org)", note("[![build](https://x.org/b.svg)](https://x.org)"))
        assert.are.equal(
            '[<span><img src="../../notes/img/a.png"/></span>](https://x.org)',
            note("[![logo](img/a.png)](https://x.org)")
        )
        assert.are.equal("[see Plan and t](<Work/Plan.md>)", note("[see [[Plan]] and [t](Plan.md)](Plan.md)"))
        assert.are.equal("[a b](https://x.org)", note("[a [b](https://y.org)](https://x.org)"))
    end)

    it("leaves Markdown links and pictures in code and after an escaped bracket", function()
        local text =
            "```\n[t](Plan.md) ![a](img/a.png)\n```\n\n    [t](Plan.md)\n\n`[t](Plan.md)` \\[t](Plan.md) \\![a](a.png)"

        assert.are.equal((text:gsub("%(a%.png%)$", "(<img/a.png>)")), note(text))
        assert.are.equal("[t\\](x)](<Work/Plan.md>)", note("[t\\](x)](Plan.md)"))
    end)

    it("does not take an HTML line or a link definition over dashes or equal signs for a heading", function()
        local html = '<div align="center">\n---\n\n<p align="center">x</p>\n===\n\n  <br>\n---'

        assert.are.equal(html, note(html))
        assert.are.equal("[a]: <Work/Plan.md>\n---\n[x][a]", note("[a]: Work/Plan.md\n---\n[x][a]"))
    end)

    it("drops the query of a local address before the search and keeps the anchor with what follows it", function()
        assert.are.equal(
            '<span><img src="../../notes/img/a.png"/></span> [t](<Work/Plan.md>)',
            note("![x](img/a.png?raw=true) [t](Plan.md?raw=true)")
        )
        assert.are.equal("[t](<Work/Plan.md?pos=#goals>)", note("[t](Plan.md?x=1#Goals)"))
        assert.are.equal("[t](<Work/Plan.md?pos=#goalsx>)", note("[t](Plan.md#Goals?x)"))
        assert.are.equal("[a]: <Work/Plan.md?pos=#goals>", note("[a]: Plan.md?raw=true#Goals"))
    end)

    it("leaves the text of a link with an empty address", function()
        assert.are.equal("t u x", note("[t]() [u](<>) ![x]()"))
    end)
end)
