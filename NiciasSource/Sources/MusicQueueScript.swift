import Foundation

/// Use a fixed program. Paths, titles, and one-based positions are AppleScript arguments.
enum MusicQueueScript {
    static let source = #"""
    on ordinalOf(wanted, candidates)
        considering case
            repeat with j from 1 to count candidates
                if item j of candidates is wanted then return j
            end repeat
        end considering
        return 0
    end ordinalOf

    on destination(op, currentPath, expected, lastDirect)
        set n to my ordinalOf(currentPath, expected)
        if currentPath is "" and lastDirect > 0 then set n to lastDirect
        if n is 0 then return "external"
        if op is "next" then
            if n ≥ (count expected) then return "last"
            return n + 1
        end if
        if n ≤ 1 then return "first"
        return n - 1
    end destination

    on pathsOf(locations)
        set resultPaths to {}
        repeat with entry in locations
            try
                set end of resultPaths to POSIX path of (contents of entry)
            on error
                set end of resultPaths to ""
            end try
        end repeat
        return resultPaths
    end pathsOf

    on matchesQueue(pl, expected)
        tell application "/System/Applications/Music.app"
            if (count of tracks of pl) is not (count expected) then return false
            set actualPaths to my pathsOf((get location of every file track of pl))
        end tell
        considering case
            return actualPaths is equal to expected
        end considering
    end matchesQueue

    on prepareQueue(albumTitle, expected, queueName, queueTag)
        tell application "/System/Applications/Music.app"
            set oldQueue to missing value
            set savedQueues to get (every user playlist whose name is queueName)
            repeat with saved in savedQueues
                if (description of saved) is queueTag then
                    set oldQueue to contents of saved
                    if my matchesQueue(oldQueue, expected) then return oldQueue
                    exit repeat
                end if
            end repeat

            -- Two batch queries scoped to the album, never one library scan per song.
            set refs to get (every file track of library playlist 1 whose album is albumTitle)
            if (count refs) < (count expected) then return missing value
            set locs to get (location of every file track of library playlist 1 whose album is albumTitle)
            set candidates to my pathsOf(locs)
            set orderedRefs to {}
            repeat with wanted in expected
                set k to my ordinalOf(contents of wanted, candidates)
                if k is 0 then return missing value
                set end of orderedRefs to item k of refs
            end repeat

            set freshQueue to make new user playlist with properties {name:queueName, description:queueTag}
            try
                repeat with refItem in orderedRefs
                    duplicate (contents of refItem) to freshQueue
                end repeat
                if not my matchesQueue(freshQueue, expected) then error "曲目顺序未能通过校验"
            on error msg number errNum
                delete freshQueue
                error msg number errNum
            end try
            if oldQueue is not missing value then delete oldQueue
            return freshQueue
        end tell
    end prepareQueue

    on run argv
        set op to item 1 of argv
        set albumTitle to item 2 of argv
        set previousMode to item 3 of argv
        set lastDirect to item 4 of argv as integer
        set expected to items 5 thru -1 of argv
        set queueName to "Nicias Queue"
        set queueTag to "Nicias managed album queue v1"
        set pl to missing value
        tell application "/System/Applications/Music.app"
            if op is "next" or op is "previous" then
                set currentPath to ""
                try
                    set currentPath to POSIX path of (get location of current track)
                end try
                set pos to my destination(op, currentPath, expected, lastDirect)
                if pos is not "external" and previousMode is "queue" then
                    try
                        set activeList to get current playlist
                        if (description of activeList) is queueTag then
                            set pl to activeList
                        else if class of activeList is user playlist then
                            set pos to "external"
                        end if
                    end try
                end if
                if pos is "external" then
                    if op is "next" then
                        next track
                    else
                        previous track
                    end if
                    return "external"
                end if
                if pos is "first" or pos is "last" then return pos
            else
                set pos to op as integer
                try
                    set pl to my prepareQueue(albumTitle, expected, queueName, queueTag)
                on error msg number errNum
                    if errNum is -1743 or errNum is -10004 or errNum is -1712 then error msg number errNum
                end try
            end if
            set wantedPath to item pos of expected
            if pl is not missing value then
                try
                    set targetPath to POSIX path of (get location of file track pos of pl)
                    considering case
                        if targetPath is wantedPath then
                            set shuffle enabled to false
                            play track pos of pl once false
                            return "queue"
                        end if
                    end considering
                on error msg number errNum
                    if errNum is -1743 or errNum is -10004 or errNum is -1712 then error msg number errNum
                end try
            end if
            play (POSIX file wantedPath)
            return "direct:" & (pos as text)
        end tell
    end run
    """#
}
