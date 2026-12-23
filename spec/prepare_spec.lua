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
            '<span><img src="../../notes/img/a.png"/></span>  \nThe route is in [Plan](<Work/Plan.md>), **see it**.',
            note("![[a.png]]\nThe route is in [[Plan]], **see it**.")
        )
        assert.are.equal(
            '- step  \n- <span><img src="../../notes/img/a.png"/></span>  \n  photo of [Plan](<Work/Plan.md>)',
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
        assert.are.equal("[[Plan  \nPlan]] [[Plan", note("[[Plan\nPlan]] [[Plan"))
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
            "   ````js\n[[Plan]]\n   ````  \r\n[Plan](<Work/Plan.md>)  \r\n",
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
            "Text  \n    ```  \n[Plan](<Work/Plan.md>)  \n\n```a`b``` [Plan](<Work/Plan.md>)",
            note("Text\n    ```\n[[Plan]]\n\n```a`b``` [[Plan]]")
        )
    end)

    it("rewrites wiki links in quotes and callouts", function()
        assert.are.equal(
            "> <strong>[Plan](<Work/Plan.md>)</strong>  \n> see [Plan](<Work/Plan.md>)  \n>> [Plan](<Work/Plan.md>)",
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
        assert.are.equal(
            "Text  \n\n    [[Plan]]\n \t\n  \t[[Plan]]\n",
            note("Text\n\n    [[Plan]]\n \t\n  \t[[Plan]]\n")
        )
        assert.are.equal("Text  \n\n    a\n    [[Plan]]", note("Text\n\n    a\n    [[Plan]]"))
        assert.are.equal(
            "Text  \n \n    a\n[Plan](<Work/Plan.md>)  \n    [Plan](<Work/Plan.md>)",
            note("Text\n \n    a\n[[Plan]]\n    [[Plan]]")
        )
    end)

    it("rewrites wiki links in an indented line right after a paragraph or inside a list item", function()
        assert.are.equal("Text  \n    [Plan](<Work/Plan.md>)", note("Text\n    [[Plan]]"))
        assert.are.equal("- a  \n\n    [Plan](<Work/Plan.md>)", note("- a\n\n    [[Plan]]"))
        assert.are.equal("  * a  \n\n\t[Plan](<Work/Plan.md>)", note("  * a\n\n\t[[Plan]]"))
        assert.are.equal("+  \n\n    [Plan](<Work/Plan.md>)", note("+\n\n    [[Plan]]"))
        assert.are.equal("12) a  \n\n    [Plan](<Work/Plan.md>)", note("12) a\n\n    [[Plan]]"))
        assert.are.equal("- a  \n  b  \n\n    [Plan](<Work/Plan.md>)", note("- a\n  b\n\n    [[Plan]]"))
        assert.are.equal("1. a  \n\n    [Plan](<Work/Plan.md>)", note("1. a\n\n    [[Plan]]"))
    end)

    it("takes an indented line for code again once a paragraph ends the list", function()
        assert.are.equal("- a  \n\nText  \n\n    [[Plan]]", note("- a\n\nText\n\n    [[Plan]]"))
        assert.are.equal("-a  \n\n    [[Plan]]", note("-a\n\n    [[Plan]]"))
    end)

    it("returns a note without links and headings byte for byte and keeps the line endings around them", function()
        assert.are.equal(
            "#tag Title  \r\n\r\n> [a] [b] [^1] [c] (d)  \r\n- `code` and \\[ é ∆ 😀  \r\n\r\n"
                .. "    indented  \r\n```\r\n[[Plan]]\r\n```\r\n[ [Plan]] [[Plan] ]\tend",
            note(
                "#tag Title\r\n\r\n> [a] [b] [^1] [c] (d)\r\n- `code` and \\[ é ∆ 😀\r\n\r\n"
                    .. "    indented\r\n```\r\n[[Plan]]\r\n```\r\n[ [Plan]] [[Plan] ]\tend"
            )
        )
        assert.are.equal("", note(""))
        assert.are.equal("a  \r\n[Plan](<Work/Plan.md>)  \r\n\r\nb", note("a\r\n[[Plan]]\r\n\r\nb"))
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
        assert.are.equal('## <a id="goals"></a>Goals  \n', note("## Goals\n"))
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
            '# <a id="goals"></a>Goals  \n## <a id="goals-1"></a>Goals  \n'
                .. '# <a id="goals-1-1"></a>Goals 1  \n# <a id="goals-2"></a>Goals',
            note("# Goals\n## Goals\n# Goals 1\n# Goals")
        )
        assert.are.equal('# <a id="goals"></a>Goals', note("# Goals"))
    end)

    it("gives no id to a heading in code, a tag without a space, an empty heading or seven hash signs", function()
        assert.are.equal(
            "```\n# Goals\n```\n\n    # Goals\n#Goals  \n#  \n##   \n### ###  \n####### Goals  \n    # Goals",
            note("```\n# Goals\n```\n\n    # Goals\n#Goals\n#\n## \n### ###\n####### Goals\n    # Goals")
        )
    end)

    it("puts the id into a heading that starts in a list item or a quote", function()
        assert.are.equal('- # <a id="in-list"></a>In list  \n  text', note("- # In list\n  text"))
        assert.are.equal('> 1. ## <a id="b"></a>B ##', note("> 1. ## B ##"))
        assert.are.equal('> # <a id="a"></a>A  \n- # <a id="a-1"></a>A', note("> # A\n- # A"))
        assert.are.equal("- #tag  \n> <strong># A</strong>", note("- #tag\n> [!note] # A"))
    end)

    it("leaves the id to a heading outside lists and quotes when both have the same one", function()
        assert.are.equal('> # A  \n\n# <a id="a"></a>A  \n\n<a href="#a">A</a>', note("> # A\n\n# A\n\n[[#A]]"))
        assert.are.equal('- # A  \n\n<a id="a"></a>A  \n===', note("- # A\n\nA\n==="))
        assert.are.equal('- # <a id="a"></a>A  \n\n```\n# A\n```', note("- # A\n\n```\n# A\n```"))
    end)

    it("gives no id to code that starts in a list item", function()
        assert.are.equal("-     # a  \n1.      # b  \n-\t\t# c", note("-     # a\n1.      # b\n-\t\t# c"))
        assert.are.equal('-    # <a id="a"></a>a', note("-    # a"))
    end)

    it("gives an id to a one-line paragraph underlined with equal signs or dashes", function()
        assert.are.equal('<a id="goals"></a>Goals  \n===  \n', note("Goals\n===\n"))
        assert.are.equal(
            'Text  \n\n  <a id="see-plan"></a>See [Plan](<Work/Plan.md>)  \r\n   -  \r\n',
            note("Text\n\n  See [[Plan]]\r\n   -  \r\n")
        )
        assert.are.equal(
            '<a id="goals"></a>Goals  \n===  \n\n<a id="goals-1"></a>Goals  \n---',
            note("Goals\n===\n\nGoals\n---")
        )
    end)

    it("gives no id to a longer paragraph, a list item, a quote or a line over a broken underline", function()
        assert.are.equal(
            "a  \nb  \n===  \n\na  \n    ===  \n\na  \n= =  \n\n- a  \n---  \n\n> a  \n---  \n\n"
                .. "```\na\n```\n---  \n\na  \n```\n---",
            note("a\nb\n===\n\na\n    ===\n\na\n= =\n\n- a\n---\n\n> a\n---\n\n```\na\n```\n---\n\na\n```\n---")
        )
        assert.are.equal('# <a id="a"></a>A  \n---', note("# A\n---"))
        assert.are.equal("\n---  \na  \n\n\n---", note("\n---\na\n\n\n---"))
    end)

    it("gives no id to the front matter and starts a paragraph after it", function()
        assert.are.equal("**title:** x  \n\n", note("---\n# x\ntitle: x\n...\n"))
        assert.are.equal('**title:** x  \n\n<a id="goals"></a>Goals  \n===', note("---\ntitle: x\n---\nGoals\n==="))
        assert.are.equal('---  \n\n<a id="goals"></a>Goals  \n===', note("---\n\nGoals\n==="))
        assert.are.equal('----  \n# <a id="a"></a>A  \n---', note("----\n# A\n---"))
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

    it("keeps the anchor of a page as written and turns the page of a document into its position", function()
        local paths = { "Index.md", "page.html", "doc.pdf", "scan.djvu" }

        assert.are.equal("[p](<page.html?pos=#Section_A>)", note("[p](page.html#Section_A)", "Index.md", paths))
        assert.are.equal(
            "[p](<page.html?pos=#Раздел 1>)",
            note("[p](page.html#Раздел%201)", "Index.md", paths)
        )
        assert.are.equal("[p](<page.html>)", note("[p](page.html#)", "Index.md", paths))
        assert.are.equal("[doc.pdf > page=5](<doc.pdf?pos=5>)", note("[[doc.pdf#page=5]]", "Index.md", paths))
        assert.are.equal("[s](<scan.djvu?pos=12>)", note("[s](scan.djvu#page=12&zoom=2)", "Index.md", paths))
        assert.are.equal("[d](<doc.pdf>)", note("[d](doc.pdf#Intro)", "Index.md", paths))
        assert.are.equal("[a]: <doc.pdf?pos=5>", note("[a]: doc.pdf#page=5", "Index.md", paths))
    end)

    it("links an id written in the note as it is", function()
        local anchor = '<a id="Custom_ID"></a>  \n'

        assert.are.equal(anchor .. '<a href="#Custom_ID">x</a>', note('<a id="Custom_ID"></a>\n[x](#Custom_ID)'))
        assert.are.equal(anchor .. '<a href="#Custom_ID">x</a>', note('<a id="Custom_ID"></a>\n[[#Custom_ID|x]]'))
        assert.are.equal(anchor .. '<a href="#custom_id">x</a>', note('<a id="Custom_ID"></a>\n[x](#custom_ID)'))
        assert.are.equal('<a name="B">b</a> <a href="#B">x</a>', note('<a name="B">b</a> [x](#B)'))
        assert.are.equal(
            '<a id="C" name="D"></a> <a href="#C">x</a> <a href="#D">y</a>',
            note('<a id="C" name="D"></a> [x](#C) [y](#D)')
        )
        assert.are.equal('<a id="C"></a> [Index](<Index.md>)', note('<a id="C"></a> [[Index]]'))
        assert.are.equal('<a id=""></a> [Index](<Index.md>)', note('<a id=""></a> [[Index]]'))
        assert.are.equal('`<a id="B">` <a href="#b">x</a>', note('`<a id="B">` [x](#B)'))
        assert.are.equal(
            anchor .. "[x](<Index.md?pos=#Custom_ID>)",
            note('<a id="Custom_ID"></a>\n[x](Index.md#Custom_ID)')
        )
    end)

    it("takes only an id that stays on the page for a written one", function()
        local paths = { "Index.md", "Work/Plan.md" }
        local tail = '\n\n# <a id="goals"></a>Goals  \n<a href="#goals">x</a>'

        for _, text in ipairs({
            '<!-- <a id="Goals"></a> -->  ',
            '<!-- a\n<a id="Goals"></a>\n-->  ',
            '```\n<a id="Goals"></a>\n```',
        }) do
            assert.are.equal(text .. tail, note(text .. "\n\n# Goals\n[x](#Goals)"))
        end
        for _, tag in ipairs({
            '$<a id="Goals">$',
            '<Tabs id="Goals">',
            '<input name="Goals">',
            '\\<a id="Goals">',
            "<a id>",
        }) do
            assert.is_truthy(note(tag .. "\n\n# Goals\n[x](#Goals)"):find('<a href="#goals">x</a>', 1, true), tag)
        end
        assert.are.equal(
            '<a id="Goals"></a> [x](<Work/Plan.md?pos=#goals>)',
            note('<a id="Goals"></a> [x](Work/Plan.md#Goals)', "Index.md", paths)
        )
    end)

    it("escapes the characters of an anchor that would end the address", function()
        local paths = { "Index.md", "page.html" }

        assert.are.equal("[p](<page.html?pos=#a&lt;b&gt;c>)", note("[p](page.html#a%3Cb%3Ec)", "Index.md", paths))
        assert.are.equal("[p](<page.html?pos=#A -&gt; B>)", note("[[page.html#A -> B|p]]", "Index.md", paths))
        assert.are.equal("[p]: <page.html?pos=#a&gt;b>", note("[p]: page.html#a%3Eb", "Index.md", paths))
        assert.are.equal('<a id=\'a"&b\'></a> <a href="#a&quot;&amp;b">x</a>', note("<a id='a\"&b'></a> [x](#a%22&b)"))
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
        local text = '[t] (Plan.md) [t](Plan.md [t](Plan .md) [t](Plan.md x) [t](Plan.md "x) [t](<Plan.md) [t]'

        assert.are.equal(text .. "  \n(Plan.md)", note(text .. "\n(Plan.md)"))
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
        assert.are.equal("[plan]: <Work/Plan.md>  \n", note("[plan]: Plan.md\n"))
        assert.are.equal(
            '  [Plan]:\t<Work/Plan.md?pos=#goals-here> "Plan"  \r\n',
            note('  [Plan]:\t<Plan.md#Goals%20here> "Plan"\r\n')
        )
        assert.are.equal("[a]: <Work/Plan.md> 'x'  \n[b]: <Work/Plan.md> (y)", note("[a]: Plan 'x'\n[b]: Plan (y)"))

        assert.are.equal(
            "[m]: Missing.md '[[Plan]]'  \n[x]: https://x.org  \n[s]: #Goals  \n[e]: <>  \n    [c]: Plan",
            note("[m]: Missing.md '[[Plan]]'\n[x]: https://x.org\n[s]: #Goals\n[e]: <>\n    [c]: Plan")
        )
        assert.are.equal("[^a b]: Plan.md  \n[^a b]", note("[^a b]: Plan.md\n[^a b]"))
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

    it("leaves inline code that goes on in the next lines of its paragraph", function()
        assert.are.equal(
            "a `b\n[[Plan]] $x\n==c==` [Plan](<Work/Plan.md>)  \nd",
            note("a `b\n[[Plan]] $x\n==c==` [[Plan]]\nd")
        )
        assert.are.equal("> - ``a\n>   [[Plan]]`` b", note("> - ``a\n>   [[Plan]]`` b"))
        assert.are.equal("`a\nb` `c\n[[Plan]]`", note("`a\nb` `c\n[[Plan]]`"))
        assert.are.equal("`a\r\n[[Plan]]`  \r\nb", note("`a\r\n[[Plan]]`\r\nb"))
    end)

    it("joins inline code only inside one paragraph and outside comments and formulas", function()
        local link = "[Plan](<Work/Plan.md>)"

        assert.are.equal("<b>a</b> `b\nc` " .. link .. "  \n" .. link, note("<b>a</b> `b\nc` [[Plan]]\n[[Plan]]"))
        assert.are.equal("a `b\n<b>c</b>` " .. link, note("a `b\n<b>c</b>` [[Plan]]"))
        assert.are.equal("a `b  \n<div>c` " .. link .. "</div>", note("a `b\n<div>c` [[Plan]]</div>"))
        assert.are.equal(
            "> <strong>Don`t</strong>  \n> It`s " .. link .. "  \n> b",
            note("> [!note] Don`t\n> It`s [[Plan]]\n> b")
        )
        assert.are.equal('<a id="a-b"></a>a `b  \n===  \nc` ' .. link, note("a `b\n===\nc` [[Plan]]"))
        assert.are.equal("a <!-- ` -->  \n" .. link .. " `x`", note("a <!-- ` -->\n[[Plan]] `x`"))
        assert.are.equal(
            "[B](https://x.y) `a\nb` " .. link .. "  \n`x`",
            note("[![B](https://x.y/b.svg)](https://x.y) `a\nb` [[Plan]]\n`x`")
        )
        assert.are.equal(
            "- a  \n  - b  \n\n    <!-- c --> `x  \n    " .. link .. " ` y",
            note("- a\n  - b\n\n    <!-- c --> `x\n    [[Plan]] ` y")
        )
        assert.are.equal("``$a`b$`` c  \n" .. link .. " `x`", note("$a`b$ c\n[[Plan]] `x`"))
    end)

    it("ends inline code without closing backticks together with its paragraph", function()
        local link = "[Plan](<Work/Plan.md>)"

        assert.are.equal("a `b  \n\n" .. link .. "`", note("a `b\n\n[[Plan]]`"))
        assert.are.equal("- a `b  \n- " .. link .. "`", note("- a `b\n- [[Plan]]`"))
        assert.are.equal("- a `b  \n    - " .. link .. "`", note("- a `b\n    - [[Plan]]`"))
        assert.are.equal("a `b  \n> " .. link .. "`", note("a `b\n> [[Plan]]`"))
        assert.are.equal('# <a id="a-b"></a>a `b  \n' .. link .. "`", note("# a `b\n[[Plan]]`"))
        assert.are.equal("a `b  \n" .. link .. "``", note("a `b\n[[Plan]]``"))
        assert.are.equal('a `b <b class="c"\n>d</b> ' .. link, note('a `b <b class="c"\n>d</b> [[Plan]]'))
    end)

    it("does not take an HTML line or a link definition over dashes or equal signs for a heading", function()
        assert.are.equal(
            '<div align="center">  \n---  \n\n<p align="center">x</p>  \n===  \n\n  <br />  \n---',
            note('<div align="center">\n---\n\n<p align="center">x</p>\n===\n\n  <br>\n---')
        )
        assert.are.equal("[a]: <Work/Plan.md>  \n---  \n[x][a]", note("[a]: Work/Plan.md\n---\n[x][a]"))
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

describe("prepare.note formatting", function()
    it("ends every line with text outside code with two spaces before its line ending", function()
        assert.are.equal("a  \nb  \r\n\n \t\nc", note("a\nb\r\n\n \t\nc"))
        assert.are.equal("> a  \n- b  \n| c |  \n", note("> a\n- b\n| c |\n"))
    end)

    it("leaves a line that already ends with a backslash or two spaces and a line in code", function()
        assert.are.equal("a\\\nb  \nc   \r\n", note("a\\\nb  \nc   \r\n"))
        assert.are.equal("```\na\n```\n\n    b\n", note("```\na\n```\n\n    b\n"))
    end)

    it("replaces the front matter with a bold line per property and an empty line after them", function()
        assert.are.equal("**title:** x  \n**tags:** a, b  \n\nText", note("---\ntitle: x\ntags: [a, b]\n---\nText"))
        assert.are.equal("**title:** x  \r\n\r\nText", note("---\r\ntitle: x\r\n...\r\nText"))
    end)

    it("takes the quotes off scalars and list items and joins a list with commas", function()
        assert.are.equal(
            "**a:** x y  \n**b:** z  \n**c:** p, q, r  \n**d:** s, t  \n\n",
            note('---\na: "x y"\nb: \'z\'\nc: ["p", \'q\', r]\nd:\n  - "s"\n- t\n---\n')
        )
    end)

    it("joins indented lines to the value of the key above and skips comments and keys without a value", function()
        assert.are.equal(
            "**description:** long text  \n**author:** name: N  \n\n",
            note("---\n# c\ndescription: >-\n  long\n  text\nauthor:\n  name: N\nempty:\n---\n")
        )
    end)

    it("removes an empty front matter and leaves one without the closing line", function()
        assert.are.equal("Text", note("---\n---\nText"))
        assert.are.equal("Text", note("---\n# c\nempty:\n---\nText"))
        assert.are.equal("Text", note("---\ntags: []\naliases: [ ]\n---\nText"))
        assert.are.equal("**a:** b  \n**c:** d  \n\n", note("---\na: b\n# note\nc: d\n---\n"))
        assert.are.equal("---  \ntitle: x  \n", note("---\ntitle: x\n"))
    end)

    it("escapes Markdown and HTML in the values of the front matter and rewrites only wiki links", function()
        assert.are.equal(
            "**link:** [Plan](<Work/Plan.md>)  \n"
                .. "**my\\_note:** \\*a\\* &lt;b> &amp; \\[t\\](Plan.md) \\$5 \\`c\\` \\~e\\~ \\| \\\\ x  \n\n",
            note('---\nlink: "[[Plan]]"\nmy_note: *a* <b> & [t](Plan.md) $5 `c` ~e~ | \\ x\n---\n')
        )
        assert.are.equal(
            '**pic:** <span><img src="../../notes/img/a.png"/></span>  \n\n',
            note('---\npic: "![[a.png]]"\n---\n')
        )
        assert.are.equal("**link:** [Plan](<Work/Plan.md>)  \n\n", note("---\nlink: [[Plan]]\n---\n"))
        assert.are.equal("**a:** 50%% %%x%%  \n\n", note("---\na: 50%% %%x%%\n---\n"))
    end)

    it("takes a block between lines of three dashes without a key first for text", function()
        assert.are.equal(
            '---  \n\nIntro  \n\n# <a id="one"></a>One  \n\nText  \n\n---  \n\nEnd',
            note("---\n\nIntro\n\n# One\n\nText\n\n---\n\nEnd")
        )
        assert.are.equal('---  \n# <a id="one"></a>One  \n\n---  \nEnd', note("---\n# One\n\n---\nEnd"))
        assert.are.equal("---  \n- a: b  \n\n---  \nEnd", note("---\n- a: b\n\n---\nEnd"))
    end)

    it("takes empty lines and comments before the first key for front matter", function()
        assert.are.equal("**a:** b  \n\nText", note("---\n\n# c\n\na: b\n---\nText"))
        assert.are.equal("Text", note("---\n\n---\nText"))
        assert.are.equal("Text", note("---\n a: b\n c: d\n---\nText"))
    end)

    it("cuts a comment between two pairs of percent signs on one line and leaves an unclosed one as text", function()
        assert.are.equal("a  b ", note("a %%hidden%% b %%x%%"))
        assert.are.equal("Sale 50%% off  \nnext", note("Sale 50%% off\nnext"))
        assert.are.equal("%% 100% sure  \nb", note("%% 100% sure\nb"))
    end)

    it("cuts a block comment from a line that starts with percent signs to the closing ones or the end", function()
        assert.are.equal("a  \nb", note("a\n%%\nhidden\n%%\nb"))
        assert.are.equal(" c", note("  %%a\nb%% c"))
        assert.are.equal("a  \n", note("a\n%%\nb%% %%\nc"))
        assert.are.equal("a  \n", note("a\n  %% note\nrest\n\n# H"))
    end)

    it("cuts a block comment that starts in a list item and keeps the item", function()
        assert.are.equal("Text:  \n- &nbsp;  \n- shown", note("Text:\n- %% todo\n  hidden\n  %%\n- shown"))
        assert.are.equal("1. &nbsp;  \n    c  \n2. shown", note("1. %% x\n   hidden %% c\n2. shown"))
        assert.are.equal("- &nbsp;  \n  shown", note("- %%\n  hidden\n\n  hidden\n  %%\n  shown"))
        assert.are.equal("- a  \n- shown", note("- a\n  %%\n  hidden\n  %%\n- shown"))
        assert.are.equal("- a  \n- shown", note("- a\n\t%%\n\thidden\n\t%%\n- shown"))
        assert.are.equal("- - &nbsp;  \n- shown", note("- - %%\n    hidden\n    %%\n- shown"))
        assert.are.equal("- ☐ &nbsp;  \r\n- shown", note("- [ ] %%\r\n  hidden\r\n  %%\r\n- shown"))
        assert.are.equal("Text  \n- &nbsp;  \n- shown", note("Text\n- %%hidden%%\n- shown"))
    end)

    it("cuts a block comment that starts in a quote and keeps a line of the quote", function()
        assert.are.equal("> a  \n>  \n> b", note("> a\n> %%\n> hidden\n> %%\n> b"))
        assert.are.equal("> a  \n>  \n>  c", note("> a\n> %%\n> hidden %% c"))
        assert.are.equal("> >  \n> > shown", note("> > %%\n> hidden\n> > %%\n> > shown"))
        assert.are.equal("- >  \n  > shown", note("- > %%\n  > hidden\n  > %%\n  > shown"))
        assert.are.equal(
            "> <strong>Plan</strong>  \n> - ☐ &nbsp;  \n> - ☐ shown",
            note("> [!todo] Plan\n> - [ ] %%\n>   hidden\n>   %%\n> - [ ] shown")
        )
    end)

    it("ends an unclosed block comment together with its list item or quote", function()
        assert.are.equal("- &nbsp;  \n- shown", note("- %% x\n  hidden\n- shown"))
        assert.are.equal("- a  \n- shown", note("- a\n  %%\n  hidden\n- shown"))
        assert.are.equal("- &nbsp;  \n\nshown", note("- %%\n  hidden\n\n  hidden\n\nshown"))
        assert.are.equal("> a  \n>  \n\nshown", note("> a\n> %%\n> hidden\n\nshown"))
        assert.are.equal("> - &nbsp;  \n>  \n> shown", note("> - %% x\n>   hidden\n>\n> shown"))
        assert.are.equal("- > - &nbsp;  \n  >  \n  > shown", note("- > - %% x\n  >\n  > shown"))
        assert.are.equal("- &nbsp;  \n- &nbsp;  \n- shown", note("- %%\n- %%\n- shown"))
    end)

    it("leaves an empty line for a line of only a comment", function()
        assert.are.equal("Text  \n\n---  \n\nNext", note("Text\n%% hidden %%\n---\n\nNext"))
        assert.are.equal("- a  \n\n  ---", note("- a\n  %% hidden %%\n  ---"))
    end)

    it("keeps the indent of a quote in a list item when it cuts a comment", function()
        assert.are.equal("1. a  \n\n   >  \n   > b", note("1. a\n\n   > %%hidden%%\n   > b"))
        assert.are.equal("1. a  \n\n   >  \n   > b", note("1. a\n\n   > %%\n   > hidden\n   > %%\n   > b"))
    end)

    it("closes a block comment of a list item or a quote on a line without their markers", function()
        assert.are.equal("- &nbsp;  \n- shown", note("- %%\nhidden\n%%\n- shown"))
        assert.are.equal("> - &nbsp;  \n> - shown", note("> - %%\n> hidden\n>   %%\n> - shown"))
    end)

    it("does not take percent signs in code or escaped ones for a comment", function()
        assert.are.equal("`%%a%%` \\%%b%%  \n```\n%%\n```", note("`%%a%%` \\%%b%%\n```\n%%\n```"))
        assert.are.equal("Text  \n\n    %%\n", note("Text\n\n    %%\n"))
        assert.are.equal("a  \n\t%%  \nb", note("a\n\t%%\nb"))
    end)

    it("cuts a block id after a space at the end of a line and a line of only a block id", function()
        assert.are.equal(
            'Text  \nNext  \r\n- item  \n# <a id="goals"></a>Goals',
            note("Text ^abc-1\nNext\t^X9  \r\n^id\n- item ^q\n# Goals ^h")
        )
    end)

    it("keeps a caret without a space before it, with other characters after it or in code", function()
        assert.are.equal(
            "E=mc^2  \n10 m^2  \na ^b c  \na ^b_c  \n`x ^abc`  \n```\nx ^abc\n```",
            note("E=mc^2\n10 m^2\na ^b c\na ^b_c\n`x ^abc`\n```\nx ^abc\n```")
        )
    end)

    it("draws an empty or a checked box for a task in any kind of list, nested and in a quote", function()
        assert.are.equal(
            "- ☐ a  \n* ☑ b  \n+ ☑\tc  \n1. ☐ d  \n2) ☑ e  \n  - ☐ [Plan](<Work/Plan.md>)  \n> - ☐ g",
            note("- [ ] a\n* [x] b\n+ [X]\tc\n1. [ ] d\n2) [x] e\n  - [ ] [[Plan]]\n> - [ ] g")
        )
    end)

    it("leaves other marks, a box without a space after it, a box outside a list and in code as text", function()
        assert.are.equal(
            "- [-] a  \n- [/] b  \n- [1] c  \n- [x]  \n- [ ]x  \n[ ] d  \n`- [ ] e`  \n```\n- [ ] f\n```",
            note("- [-] a\n- [/] b\n- [1] c\n- [x]\n- [ ]x\n[ ] d\n`- [ ] e`\n```\n- [ ] f\n```")
        )
    end)

    it("turns the first line of a callout into a bold title with the text after the type", function()
        assert.are.equal(
            "> <strong>My **title** [Plan](<Work/Plan.md>)</strong>  \n> body",
            note("> [!tip] My **title** [[Plan]]\n> body")
        )
        assert.are.equal("><strong>Open</strong>  \r\n> body", note(">[!note]+ Open\r\n> body"))
    end)

    it("names a callout without a title by its type as Obsidian does", function()
        assert.are.equal("> <strong>Note</strong>  \n> a", note("> [!NOTE]\n> a"))
        assert.are.equal("> <strong>My type</strong>", note("> [!my-type]-"))
        assert.are.equal("> <strong>Note</strong>", note("> [!note|wide]"))
        assert.are.equal("> <strong>A   b</strong>", note("> [! a - b ] \t"))
        assert.are.equal("> <strong>A b</strong>", note("> [!a  b]"))
    end)

    it("finds a callout only on the first line of a quote of any depth", function()
        assert.are.equal(
            "> a  \n> [!note] b  \n\n> > <strong>W</strong>  \n>> x",
            note("> a\n> [!note] b\n\n> > [!warning] W\n>> x")
        )
        assert.are.equal(
            "> [!note]x  \n\n>  [!note] y  \n\n[!note]  \n```\n> [!note]\n```",
            note("> [!note]x\n\n>  [!note] y\n\n[!note]\n```\n> [!note]\n```")
        )
    end)

    it("marks text between two pairs of equal signs on one line", function()
        assert.are.equal("a <mark>b c</mark> d <mark>e</mark>", note("a ==b c== d ==e=="))
        assert.are.equal("<mark>a ==b</mark> c==", note("==a ==b== c=="))
        assert.are.equal("<mark>[Plan](<Work/Plan.md>)</mark>", note("==[[Plan]]=="))
        assert.are.equal("==a  \nb==", note("==a\nb=="))
    end)

    it("needs no space after the opening signs, no space before the closing ones and no third sign", function()
        assert.are.equal("== a== x", note("== a== x"))
        assert.are.equal("==a == x", note("==a == x"))
        assert.are.equal("=<mark>b</mark>=", note("===b==="))
        assert.are.equal("====", note("===="))
        assert.are.equal("==\tx==", note("==\tx=="))
    end)

    it("does not mark in an HTML block", function()
        assert.are.equal("<div>  \n==x==  \n</div>", note("<div>\n==x==\n</div>"))
    end)

    it("does not mark after an escaped sign or in code, link addresses, autolinks and HTML tags", function()
        local text = '\\==a== `==b==` [t](https://x.org/?a==b==) <https://x.org/==c==> <span title="==d==">e</span>'
            .. " <a==b==@x.org>"

        assert.are.equal(text, note(text))
    end)

    it("cuts the colour sign of Obsidian after the opening signs", function()
        assert.are.equal(
            "<mark>red</mark> <mark>blue</mark> <mark>⚫x</mark> <mark></mark> <mark>b</mark> <mark>🟤c</mark>",
            note("==🔴red== ==🟦blue== ==⚫x== ==🟣== ==🔵b== ==🟤c==")
        )
        assert.are.equal("==🔴y", note("==🔴y"))
    end)

    it("closes an empty HTML tag with a slash in any case of its name", function()
        assert.are.equal(
            'a<br />b <BR /> <Hr class="x" /> <input type=checkbox /> <br/> <br /> </br>',
            note('a<br>b <BR> <Hr class="x"> <input type=checkbox> <br/> <br /> </br>')
        )
        assert.are.equal(
            "<wbr /><col /><area /><embed /><meta /><link /><param /><track /><source />",
            note("<wbr><col><area><embed><meta><link><param><track><source>")
        )
    end)

    it("closes an empty tag that goes on over the next lines and has > in quotes", function()
        assert.are.equal('<hr\n  class="a > b" />  \nText', note('<hr\n  class="a > b">\nText'))
        assert.are.equal("x <br title='a\n>b' /> y  \nz", note("x <br title='a\n>b'> y\nz"))
        assert.are.equal('x <br title="a\nb" /> y', note('x <br title="a\nb"> y'))
    end)

    it("escapes a tag with a name that is not an HTML element and leaves other angle brackets", function()
        assert.are.equal(
            "Run in &lt;cwd> with &lt;id x> in &lt;project-dir>, then &lt;/cwd>.",
            note("Run in <cwd> with <id x> in <project-dir>, then </cwd>.")
        )
        local text = "<center><font color=red>x</font></center> <tt>y</tt> <details><summary>s</summary></details>"
            .. " <kbd>k</kbd> a < b, x<y, <3, <-- <> <https://x.org/<b>> <a@b.org> </cwd/>"

        assert.are.equal(text, note(text))
    end)

    it("replaces a bare ampersand in an HTML block with an entity", function()
        assert.are.equal(
            '<p align="center">Tom &amp; Jerry &amp; &copy; &#169; &#xA9; &amp;x</p>  \nA &amp; B  \n\nC & D',
            note('<p align="center">Tom & Jerry &amp; &copy; &#169; &#xA9; &x</p>\nA & B\n\nC & D')
        )
        assert.are.equal("<details>  \n&amp;  \n\n&", note("<details>\n&\n\n&"))
        assert.are.equal(
            "<b>  \n&amp;  \n\nText  \n<b>  \n&  \n\n<b>x</b>  \n&",
            note("<b>\n&\n\nText\n<b>\n&\n\n<b>x</b>\n&")
        )
    end)

    it("leaves code and HTML comments as they are", function()
        assert.are.equal("`<br>` <!-- <br> & ==x== --> <br />", note("`<br>` <!-- <br> & ==x== --> <br>"))
        assert.are.equal("<!--\n<br> ==x==\n-->  \n<br />", note("<!--\n<br> ==x==\n-->\n<br>"))
        assert.are.equal("<!--\n- [ ] x\n# y\n-->", note("<!--\n- [ ] x\n# y\n-->"))
        assert.are.equal("a <!-- b\n\n\\$5", note("a <!-- b\n\n$5"))
    end)

    it("rewrites the address of a local picture in an img tag as for a Markdown picture", function()
        assert.are.equal('<img src="../../notes/img/a.png" width="200" />', note('<img src="img/a.png" width="200">'))
        assert.are.equal('<IMG SRC="../../notes/img/a.png" alt=x />', note("<IMG SRC='a.png?raw=true' alt=x />"))
        assert.are.equal(
            '<p align="center">  \n  <img src="../../notes/R&amp;D.png"\n       alt="logo" />  \n</p>',
            note('<p align="center">\n  <img src="R&D.png"\n       alt="logo">\n</p>', "Index.md", { "R&D.png" })
        )
    end)

    it("replaces an img tag of a missing or outside picture with its alt text", function()
        assert.are.equal(
            "a build &amp; test b  c d e  &amp;",
            note(
                'a <img src="https://x.org/b.svg" alt="build & test"> b <img src="b.png"> c <img src="doc.pdf" alt="d">'
                    .. ' <img alt="e"> <img src=""> <img src="" alt="&amp;">'
            )
        )
        assert.are.equal("x  \nA & B", note('<img src="b.png" alt="x">\nA & B'))
        assert.are.equal('<img src="../../notes/img/a.png" />  \nA &amp; B', note('<img src="a.png">\nA & B'))
    end)

    it("shows an inline formula as inline code with its dollar signs", function()
        assert.are.equal("Area `$a*b*c$` and `$x^2$`, `$$a\\\\b$$` ok", note("Area $a*b*c$ and $x^2$, $$a\\\\b$$ ok"))
        assert.are.equal("```$a`b``c$``` a`$b$` `$\\$x$` `$$$$`", note("$a`b``c$ a$b$ $\\$x$ $$$$"))
    end)

    it("escapes every other dollar sign outside code", function()
        assert.are.equal(
            "\\$5 and \\$10, 5 \\$ and 10 \\$, \\$ 5 or \\$ 6, \\${HOME} \\${PATH}, \\$6, \\$x\\$1, `$y$`",
            note("$5 and $10, 5 $ and 10 $, $ 5 or $ 6, ${HOME} ${PATH}, \\$6, $x$1, `$y$`")
        )
        assert.are.equal("[\\$5](https://x.org/$a) \\$`$b$`", note("[$5](https://x.org/$a) $$b$"))
    end)

    it("does not escape dollar signs in autolinks, HTML blocks and HTML tags", function()
        assert.are.equal(
            '<https://x.org/a$b> <a href="?q=$x">\\$5</a>  \n\n<div>Price $5</div>  \n<td>$9/mo</td>',
            note('<https://x.org/a$b> <a href="?q=$x">$5</a>\n\n<div>Price $5</div>\n<td>$9/mo</td>')
        )
    end)

    it("turns a block between lines that start with double dollar signs into a fenced code block", function()
        assert.are.equal(
            "Text  \n```\n$$\n\\begin{a} x \\\\ y\n$$\n```\nAfter",
            note("Text\n$$\n\\begin{a} x \\\\ y\n$$\nAfter")
        )
        assert.are.equal("````\r\n$$ a ``` b $$\r\n````\r\n", note("$$ a ``` b $$\r\n"))
        assert.are.equal("> ```\n> $$\n> a\n> $$\n> ```", note("> $$\n> a\n> $$"))
    end)

    it("keeps percent signs and a caret inside a formula and cuts a block id after it", function()
        assert.are.equal("```\n$$\nx ^2\n^2\n%%\na %%b%%\n$$\n```", note("$$\nx ^2\n^2\n%%\na %%b%%\n$$"))
        assert.are.equal("```\n$$ a %%b%% ^2\n+ y %%c%% $$\n```", note("$$ a %%b%% ^2\n+ y %%c%% $$"))
        assert.are.equal("```\n$$\nx\n%% $$\n```\n\nafter", note("$$\nx\n%% $$\n\nafter"))
        assert.are.equal("```\n$$ a %%b%% $$\n```\nc  \n`$x %%y%%$` ", note("$$ a %%b%% $$\nc\n$x %%y%%$ %%z%%"))
        assert.are.equal("```\n$$\nx\n$$\n```\nb", note("$$\nx\n$$ ^abc\nb"))
        assert.are.equal("- \\$\\$  \n  x ^2  \n  \\$\\$", note("- $$\n  x ^2\n  $$"))
    end)

    it("takes double dollar signs without a closing line before an empty line for text", function()
        assert.are.equal("\\$\\$  \na  \n\nb \\$\\$", note("$$\na\n\nb $$"))
        assert.are.equal("`$$a$$` b", note("$$a$$ b"))
        assert.are.equal("\\$ a\\$", note("$ a$"))
    end)

    local function ref(number, first)
        local id = first and ' id="fnref:' .. number .. '"' or ""
        return '<sup><a href="#fn:' .. number .. '" role="doc-noteref"' .. id .. ">" .. number .. "</a></sup>"
    end

    local function item(number, text)
        return number .. '. <a id="fn:' .. number .. '"></a>' .. text .. ' <a href="#fnref:' .. number .. '">↩</a>'
    end

    it("numbers footnotes by the first reference and lists them at the end of the note", function()
        assert.are.equal(
            "A"
                .. ref(1, true)
                .. " and B"
                .. ref(2, true)
                .. ".  \n\n\n---  \n\n"
                .. item(1, "Note b.")
                .. "  \n"
                .. item(2, "Note a.")
                .. "  \n",
            note("A[^b] and B[^a].\n\n[^a]: Note a.\n[^b]: Note b.")
        )
    end)

    it("gives a repeated reference the same number and only the first one the id to come back to", function()
        assert.are.equal(
            "x" .. ref(1, true) .. " y" .. ref(1) .. "  \r\n\r\n\r\n---  \r\n\r\n" .. item(1, "z") .. "  \r\n",
            note("x[^n] y[^N]\r\n\r\n[^n]: z\r\n")
        )
    end)

    it("numbers inline footnotes together with the others", function()
        assert.are.equal(
            "a"
                .. ref(1, true)
                .. " b"
                .. ref(2, true)
                .. " c"
                .. ref(3, true)
                .. "  \n\n\n---  \n\n"
                .. item(1, "one")
                .. "  \n"
                .. item(2, "X")
                .. "  \n"
                .. item(3, "two [Plan](<Work/Plan.md>)")
                .. "  \n",
            note("a^[one] b[^x] c^[two [[Plan]]]\n\n[^x]: X")
        )
    end)

    it("moves a definition with its lazy lines and indented lines to the end", function()
        assert.are.equal(
            "t"
                .. ref(1, true)
                .. "  \n\n\nAfter\n\n---  \n\n"
                .. '1. <a id="fn:1"></a>first  \n    lazy  \n\n    second  \n    third <a href="#fnref:1">↩</a>  \n',
            note("t[^1]\n\n[^1]: first\nlazy\n\n    second\n\tthird\n\nAfter")
        )
    end)

    it("leaves a reference without a definition as text and drops a definition without a reference", function()
        assert.are.equal("a[^x] b  \n\n", note("a[^x] b\n\n[^y]: never\n[^z]:\n"))
        assert.are.equal("a^[] b", note("a^[] b"))
    end)

    it("does not take footnotes in code, comments and the text of a link", function()
        assert.are.equal(
            "`[^1]` [t[^1]](https://x.org)   \n\n```\n[^1]: c\n```\n",
            note("`[^1]` [t[^1]](https://x.org) %%[^1]%%\n\n[^1]: n\n```\n[^1]: c\n```\n")
        )
    end)

    it("keeps the line endings of a note with CRLF in every rule and inserts before them", function()
        assert.are.equal(
            "**a:** b  \r\n\r\n> <strong>Note</strong>  \r\n> - ☐ t  \r\n\r\n```\r\n$$\r\nx\r\n$$\r\n```\r\n"
                .. "n"
                .. ref(1, true)
                .. ' <mark>m</mark> <br\r\nclass="x" /> \\$5  \r\n\r\n\r\n---  \r\n\r\n'
                .. '1. <a id="fn:1"></a>f  \r\n    g <a href="#fnref:1">↩</a>  \r\n',
            note(
                "---\r\na: b\r\n---\r\n> [!note]\r\n> - [ ] t ^id\r\n\r\n$$\r\nx\r\n$$\r\n%%\r\nc\r\n%%\r\n"
                    .. 'n[^1] ==m== <br\r\nclass="x"> $5\r\n\r\n[^1]: f\r\n    g\r\n'
            )
        )
    end)

    it("keeps a raw HTML block up to its closing tag over empty lines", function()
        assert.are.equal("<pre>  \n$5 &amp; x  \n\n$7  \n</pre>  \n\\$6", note("<pre>\n$5 & x\n\n$7\n</pre>\n$6"))
    end)

    it("ends a footnote at a heading, a quote, a list item or a new definition and keeps the first one", function()
        assert.are.equal(
            "t" .. ref(1, true) .. '  \n# <a id="h"></a>H  \n> q  \n- l  \n\n---  \n\n' .. item(1, "x") .. "  \n",
            note("t[^1]\n[^1]: x\n# H\n[^1]: y\n> q\n[^2]: z\n- l\n")
        )
    end)

    it("does not take footnotes in HTML blocks", function()
        assert.are.equal("<div>  \nx[^1]  \n</div>  \n\n", note("<div>\nx[^1]\n</div>\n\n[^1]: n\n"))
    end)

    it("does not take a footnote definition in an HTML comment", function()
        assert.are.equal("x[^1]  \n\n<!--\n[^1]: secret\n-->  \n", note("x[^1]\n\n<!--\n[^1]: secret\n-->\n"))
        assert.are.equal(
            "<!-- c -->  \nx" .. ref(1, true) .. "  \n\n\n---  \n\n" .. item(1, "n") .. "  \n",
            note("<!-- c -->\nx[^1]\n\n[^1]: n")
        )
    end)

    it("does not take an opening of an HTML comment in code for a comment", function()
        local ending = "  \n\n\n---  \n\n" .. item(1, "n") .. "  \n"

        assert.are.equal("`<!--` x" .. ref(1, true) .. ending, note("`<!--` x[^1]\n\n[^1]: n"))
        assert.are.equal("\\<!-- x" .. ref(1, true) .. ending, note("\\<!-- x[^1]\n\n[^1]: n"))
        assert.are.equal("```\n<!--\n```\nx" .. ref(1, true) .. ending, note("```\n<!--\n```\nx[^1]\n\n[^1]: n"))
        assert.are.equal(
            "<!-- a\n--> `<!--` x[^1]  \n\n<!--\n[^1]: n",
            note("<!-- a\n--> `<!--` x[^1]\n\n<!--\n[^1]: n")
        )
    end)

    it("ends a footnote before a formula block or an HTML block", function()
        assert.are.equal(
            "x" .. ref(1, true) .. "  \n\n```\n$$\na\n$$\n```\n\n---  \n\n" .. item(1, "n") .. "  \n",
            note("x[^1]\n\n[^1]: n\n$$\na\n$$")
        )
        assert.are.equal(
            "x" .. ref(1, true) .. "  \n\n<div>  \nhi  \n</div>\n\n---  \n\n" .. item(1, "n") .. "  \n",
            note("x[^1]\n\n[^1]: n\n<div>\nhi\n</div>")
        )
    end)

    it("joins the next line only to a tag of an HTML element that ends there", function()
        assert.are.equal('speed <max  \n# <a id="head"></a>Head  \n- ☐ t', note("speed <max\n# Head\n- [ ] t"))
        assert.are.equal('<img src="a.png"  \n# <a id="x"></a>x  \nb', note('<img src="a.png"\n# x\nb'))
        assert.are.equal(
            "a <b  \n\nc" .. ref(1, true) .. "\n\n---  \n\n" .. item(1, "def") .. "  \n",
            note("a <b\n[^1]: def\n\nc[^1]")
        )
    end)

    it("leaves a fenced code block in a list item indented by a tab or four spaces", function()
        assert.are.equal(
            "- Set up:  \n\t```bash\n\texport PATH=$HOME/bin ==x==\n\t```\n",
            note("- Set up:\n\t```bash\n\texport PATH=$HOME/bin ==x==\n\t```\n")
        )
        assert.are.equal(
            "1. Install:  \n\n    ```php\n    $x = new List<Item>(); %%c%%\n    ```\n",
            note("1. Install:\n\n    ```php\n    $x = new List<Item>(); %%c%%\n    ```\n")
        )
    end)

    it("leaves a fenced code block in a nested list item and in a list in a quote", function()
        assert.are.equal(
            "- a  \n  - b  \n\n    ```\n    $y ^id\n    ```\nc \\$5",
            note("- a\n  - b\n\n    ```\n    $y ^id\n    ```\nc $5")
        )
        assert.are.equal(
            "- a  \n\t- b  \n\t\t```\n\t\t- [ ] $y\n\t\t```\n",
            note("- a\n\t- b\n\t\t```\n\t\t- [ ] $y\n\t\t```\n")
        )
        assert.are.equal("> - a  \n>     ```\n>     $x\n>     ```", note("> - a\n>     ```\n>     $x\n>     ```"))
    end)

    it("leaves a fenced code block that starts on the line of a list marker", function()
        assert.are.equal(
            "1. ```sh\n   echo $HOME [[Plan]]\n   ```\n   [Plan](<Work/Plan.md>)  \n2. [Plan](<Work/Plan.md>)",
            note("1. ```sh\n   echo $HOME [[Plan]]\n   ```\n   [[Plan]]\n2. [[Plan]]")
        )
        assert.are.equal(
            "- - ~~~\n    [[Plan]]\n    ~~~\n- [Plan](<Work/Plan.md>)",
            note("- - ~~~\n    [[Plan]]\n    ~~~\n- [[Plan]]")
        )
        assert.are.equal(
            "> - ```\n>   [[Plan]]\n>   ```\n> - [Plan](<Work/Plan.md>)",
            note("> - ```\n>   [[Plan]]\n>   ```\n> - [[Plan]]")
        )
    end)

    it("ends a fenced code block together with its list item", function()
        assert.are.equal(
            "- ```\n  [[Plan]]\n\n  [[Plan]]\n- [Plan](<Work/Plan.md>)",
            note("- ```\n  [[Plan]]\n\n  [[Plan]]\n- [[Plan]]")
        )
        assert.are.equal(
            "- a  \n\n  ```\n  [[Plan]]\n\n[Plan](<Work/Plan.md>)",
            note("- a\n\n  ```\n  [[Plan]]\n\n[[Plan]]")
        )
        assert.are.equal("```\na\n```\n    [[Plan]]", note("```\na\n```\n    [[Plan]]"))
    end)

    it("leaves a block indented by four columns past the content of a list item after an empty line", function()
        assert.are.equal(
            "- a  \n\n        $x <T>\n        [[Plan]]\n",
            note("- a\n\n        $x <T>\n        [[Plan]]\n")
        )
        assert.are.equal("- a  \n\n  text \\$5  \n  [Plan](<Work/Plan.md>)", note("- a\n\n  text $5\n  [[Plan]]"))
        assert.are.equal("-   a  \n\n      [Plan](<Work/Plan.md>)", note("-   a\n\n      [[Plan]]"))
        assert.are.equal("-     a  \n\n      [[Plan]]", note("-     a\n\n      [[Plan]]"))
        assert.are.equal("- a  \n b  \n\n    [Plan](<Work/Plan.md>)", note("- a\n b\n\n    [[Plan]]"))
    end)

    it("takes every kind of list marker for the column of a list item", function()
        for _, marker in ipairs({ "* a", "+ a", "1. a", "10) a", "   - a", "-" }) do
            assert.are.equal(marker .. "  \n\n    x \\$5", note(marker .. "\n\n    x $5"))
        end
    end)

    it("closes an empty tag with a space and a slash so that a value without quotes stays whole", function()
        assert.are.equal(
            '<img src="../../notes/docs/logo.png" width=200 />',
            note('<img src="docs/logo.png" width=200>', "Index.md", { "docs/logo.png" })
        )
        assert.are.equal("a<br clear=all />b <br /> <hr class=wide />", note("a<br clear=all>b <br> <hr class=wide>"))
    end)

    it("ends a footnote at a thematic break", function()
        for _, line in ipairs({ "---", "***", " _ _ _" }) do
            assert.are.equal(
                "x" .. ref(1, true) .. "  \n\n" .. line .. "  \nNext section\n\n---  \n\n" .. item(1, "n") .. "  \n",
                note("x[^1]\n\n[^1]: n\n" .. line .. "\nNext section")
            )
        end
    end)

    it("ends a list for the code scanner when its quote ends or a fence starts left of its items", function()
        assert.are.equal("> - a  \n\n    code [[Plan]] $5\n", note("> - a\n\n    code [[Plan]] $5\n"))
        assert.are.equal("- a  \n```\nx\n```\n\n    [[Plan]]", note("- a\n```\nx\n```\n\n    [[Plan]]"))
    end)
end)
