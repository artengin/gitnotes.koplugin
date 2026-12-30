local I18n = require("gitnotes/i18n")

local LIST_LIMIT = 5

local Summary = {}

local function T(text, ...)
    local values = { ... }
    return (text:gsub("%%(%d)", function(index)
        return tostring(values[tonumber(index)])
    end))
end

local function count(list)
    return list and #list or 0
end

local function unchanged(summary)
    return not summary.stop
        and summary.downloaded == 0
        and summary.moved == 0
        and summary.deleted == 0
        and (summary.sent or 0) == 0
        and count(summary.unsent) + count(summary.kept) + count(summary.lost) == 0
        and count(summary.modified) + count(summary.failed) + count(summary.undeleted) == 0
        and not summary.previous
        and not summary.renamed
end

local function names(repositories)
    local list = {}
    for _, repository in ipairs(repositories) do
        table.insert(list, repository.repository)
    end
    return table.concat(list, ", ")
end

function Summary.new(lang)
    local _ = I18n.translator(lang)
    local texts = {}

    local SKIP_REASONS = {
        { "extension", _("file type") },
        { "hidden", _("hidden") },
        { "excalidraw", _("Excalidraw drawing") },
        { "lfs", _("Git LFS") },
        { "size", _("larger than 100 MB") },
        { "conflict", _("same name in another case") },
        { "fat", _("name not allowed on the device") },
        { "long", _("name too long") },
        { "link", _("symbolic link") },
        { "unsafe", _("unsafe path") },
    }

    local UNSENT_REASONS = {
        { "conflict", _("Changed both here and on GitHub, not sent: %1") },
        { "kept", _("Changed on GitHub too, your version is kept: %1") },
        { "occupied", _("Not sent, GitHub has another note with this name, rename the note again: %1") },
        { "token", _("Not sent, sending needs a token with the Contents: Read and write permission: %1") },
        { "denied", _("Not sent, the token needs the Contents: Read and write permission: %1") },
        { "refused", _("Not sent, will be sent next time: %1") },
        { "stopped", _("Changes not synchronized yet: %1") },
    }

    local ADD_NOTE = _("Add a note to it on GitHub, then you can create notes on the reader.")
    local GITHUB_ANSWER = _("GitHub answered: %1")

    local STOPS = {
        repository = _("Set the repository first, as owner/name."),
        token = function(stop, _summary, repository)
            local text = _("The token file has characters a GitHub token never has: %1")
            if stop.reason == "empty" then
                text = _("The token file is empty: %1")
            end
            return T(text, repository.tokenPath)
        end,
        offline = _("No network connection. Turn on Wi-Fi and try again."),
        notes = function(stop)
            local text = _("Cannot create the notes folder: %1")
            if stop.reason == "data" then
                text = _("The notes folder cannot hold the KOReader data folder: %1")
            end
            return T(text, stop.dir)
        end,
        truncated = _("The repository is too large: GitHub sent only part of its file list."),
        nothing = _("The repository has no files to download.") .. "\n" .. ADD_NOTE,
        declined = _("Nothing was changed."),
        cancelled = _("Synchronization was stopped."),
        manifest = function(stop)
            return T(_("Cannot save the list of synchronized files: %1"), tostring(stop.detail))
        end,
        branch = _("Set the branch first."),
        auth = _("GitHub did not accept the token. It may have expired: set a new one."),
        rate_limit = _("GitHub request limit reached. Try again in an hour."),
        not_found = function(stop, summary, repository)
            local text = T(
                _("Repository %1 or its branch %2 was not found on GitHub."),
                stop.repository or repository.repository,
                stop.branch or repository.branch
            )
            if summary.anonymous then
                text = text .. "\n" .. _("A private repository needs a token.")
            end
            return text
        end,
        empty = _("The repository is empty.") .. "\n" .. ADD_NOTE,
        moved = _("The repository has moved or was renamed. Check its name."),
        http = function(stop, summary)
            local text = T(_("GitHub answered with code %1. Try again later."), stop.status)
            if stop.status == 403 and not summary.anonymous then
                text = text
                    .. "\n"
                    .. _("If this repeats, check the token: it needs the Contents: Read-only permission.")
            end
            return text
        end,
        proxy = _("Turn off the HTTP proxy in the KOReader network settings."),
        timeout = _("GitHub did not answer in time. Try again."),
        certificate = function(stop)
            return T(_("Cannot verify the certificate of GitHub. The device date is %1: check the clock."), stop.date)
        end,
        network = function(stop)
            return T(_("Network error: %1"), tostring(stop.detail))
        end,
        file = function(stop)
            return T(_("Cannot write a file: %1"), tostring(stop.detail))
        end,
        response = _("GitHub sent a response that cannot be read."),
    }

    local function pathList(label, paths)
        local shown = {}
        for index = 1, math.min(#paths, LIST_LIMIT) do
            table.insert(shown, paths[index])
        end
        if #paths > LIST_LIMIT then
            table.insert(shown, "…")
        end
        return T(label, #paths) .. "\n" .. table.concat(shown, "\n")
    end

    local function skippedText(skipped)
        local counts = {}
        for _, item in ipairs(skipped) do
            counts[item.reason] = (counts[item.reason] or 0) + 1
        end
        local parts = {}
        for _, reason in ipairs(SKIP_REASONS) do
            if counts[reason[1]] then
                table.insert(parts, reason[2] .. ": " .. counts[reason[1]])
            end
        end
        return T(_("Skipped: %1 (%2)"), #skipped, table.concat(parts, ", "))
    end

    local function addUnsent(lines, unsent)
        for _, reason in ipairs(UNSENT_REASONS) do
            local paths, answers, shown = {}, {}, {}
            for _, item in ipairs(unsent) do
                if item.reason == reason[1] then
                    table.insert(paths, item.path)
                    local answer = item.detail and item.detail:gsub("%s+", " ")
                    if answer and not shown[answer] then
                        shown[answer] = true
                        table.insert(answers, T(GITHUB_ANSWER, answer))
                    end
                end
            end
            if #paths > 0 then
                table.insert(lines, pathList(reason[2], paths))
            end
            for index = 1, math.min(#answers, LIST_LIMIT) do
                table.insert(lines, answers[index])
            end
        end
    end

    local function summaryLines(summary, repository)
        local lines = {}
        if summary.stop then
            table.insert(lines, texts.stop(summary.stop, summary, repository))
        end
        if summary.renamed then
            table.insert(lines, T(_("The repository has a new name on GitHub: %1"), summary.renamed))
        end
        if (summary.sent or 0) > 0 then
            table.insert(lines, T(_("Sent to GitHub: %1"), summary.sent))
        end
        if summary.downloaded then
            table.insert(lines, T(_("Downloaded: %1"), summary.downloaded))
            table.insert(lines, T(_("Moved: %1"), summary.moved))
            table.insert(lines, T(_("Deleted: %1"), summary.deleted))
        end
        if count(summary.skipped) > 0 then
            table.insert(lines, skippedText(summary.skipped))
        end
        addUnsent(lines, summary.unsent or {})
        if count(summary.kept) > 0 then
            table.insert(lines, pathList(_("Changed on GitHub, coming back to the reader: %1"), summary.kept))
        end
        if count(summary.lost) > 0 then
            table.insert(
                lines,
                pathList(_("Deleted or renamed on GitHub, the name given on the reader is gone: %1"), summary.lost)
            )
        end
        if count(summary.modified) > 0 then
            table.insert(lines, pathList(_("Changed on the reader, left as is: %1"), summary.modified))
        end
        if count(summary.failed) > 0 then
            table.insert(lines, pathList(_("Not downloaded: %1"), summary.failed))
        end
        if count(summary.undeleted) > 0 then
            table.insert(lines, pathList(_("Not deleted: %1"), summary.undeleted))
        end
        if summary.previous then
            table.insert(lines, T(_("The previous notes folder was left as is: %1"), summary.previous))
        end
        return table.concat(lines, "\n")
    end

    local function block(done)
        local label = done.repository.repository
        local text
        if done.error then
            text = label .. "\n" .. T(_("Synchronization failed: %1"), done.error)
        elseif unchanged(done.summary) then
            text = T(_("%1: no changes"), label)
        else
            text = label .. "\n" .. summaryLines(done.summary, done.repository)
        end
        return text
    end

    function texts.stop(stop, summary, repository)
        local describe = STOPS[stop.kind]
        local text = T(_("Synchronization stopped: %1"), stop.kind)
        if type(describe) == "function" then
            text = describe(stop, summary, repository or {})
        elseif describe then
            text = describe
        end
        return text
    end

    function texts.run(result)
        local blocks = {}
        for _, done in ipairs(result.results) do
            table.insert(blocks, block(done))
        end
        local ending = {}
        if result.stop then
            table.insert(ending, texts.stop(result.stop, {}))
        end
        if #result.left > 0 then
            table.insert(ending, T(_("Not synchronized: %1"), names(result.left)))
        end
        if #ending > 0 then
            table.insert(blocks, table.concat(ending, "\n"))
        end
        return table.concat(blocks, "\n\n")
    end

    return texts
end

return Summary
