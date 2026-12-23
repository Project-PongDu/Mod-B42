-- Body part sync helper. Body damage is server-authoritative in MP: change it on the server, then push the part.
KnoxBody = KnoxBody or {}

local SYNC_ALL = 0xFFFFFFFFFFF

function KnoxBody.syncPart(part)
    if isServer() and part then
        syncBodyPart(part, SYNC_ALL)
    end
end
