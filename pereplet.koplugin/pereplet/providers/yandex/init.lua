-- «Яндекс Книги» behind the provider contract (core/provider.lua). Step 2a: sign-in and the
-- library; reading, positions and search come in the next steps.
local Cards = require("pereplet.providers.yandex.cards")
local Err = require("pereplet.core.err")

local Yandex = {}

local ID = "yandex"

local function not_yet()
    return nil, Err.new("invalid", "not yet")
end

-- deps: client, oauth, credentials, parts. The network calls (library, finish_signin, what
-- open's source does) belong in a job.
function Yandex.new(deps)
    local client, oauth, credentials, parts = deps.client, deps.oauth, deps.credentials, deps.parts

    local account = {}

    -- "signed_in"; "expired": the session ended by itself, the library on disk stays shown;
    -- "signed_out".
    function account:state()
        local c = credentials:get(ID)
        if c and type(c.access) == "string" then
            return "signed_in"
        end
        if c and c.expired then
            return "expired"
        end
        return "signed_out"
    end

    function account:signin_url()
        return oauth:authorize_url()
    end

    function account:finish_signin(code)
        local tokens, err = oauth:exchange(code)
        if not tokens then
            return nil, err
        end
        local ok, werr = credentials:set(ID, tokens)
        if not ok then
            return nil, werr
        end
        return true
    end

    function account:sign_out()
        return credentials:clear(ID)
    end

    local p = {
        id = ID,
        title = "Яндекс Книги",
        title_genitive = "Яндекс Книг",
        badge = "Я",
        capabilities = {},
    }

    function p.account()
        return account
    end

    -- Yandex has no cursor worth keeping: the client reads every page, so one call is all.
    function p.library(_, report)
        local cards, err = client:library_cards(report)
        if not cards then
            return nil, err
        end
        local items = {}
        for _, card in ipairs(cards) do
            local book = Cards.to_book(card)
            if book then
                items[#items + 1] = book
            end
        end
        return { items = items, next = nil }
    end

    p.book = not_yet
    -- A book in parts (see core/provider.lua); state is what its describe() gave before.
    function p.open(id, state)
        return parts:source(id, state)
    end

    p.pull_position = not_yet
    p.push_position = not_yet
    p.search = not_yet

    return p
end

return Yandex
