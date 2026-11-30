local Choice = require("pereplet.core.position_choice")
local Position = require("pereplet.core.position")

local A = "/6/12!/2/4/2/1:0"
local B = "/6/12!/2/4/20/1:40"
local C = "/6/30!/2/4/6/1:3"

describe("Choice", function()
    it("test_new_book_goes_silently", function()
        expect(Choice.decide({ server_start = B, sent = {}, has_local = false })):to_be("go")
        -- even when we have seen that very position: here the book has no place yet
        expect(Choice.decide({ server_start = B, last_seen = B, sent = {}, has_local = false })):to_be("go")
    end)

    it("no position at the service: nothing to do", function()
        expect(Choice.decide({ sent = {}, has_local = true, pages_apart = 40 })):to_be("stay")
        expect(Choice.decide({ sent = {}, has_local = false })):to_be("stay")
    end)

    it("test_own_echo_stays", function()
        -- what we sent comes back from the service, maybe after the answer to our request was lost
        local sent = Choice.remember_sent({}, A)
        sent = Choice.remember_sent(sent, B)
        expect(
            Choice.decide({ server_start = A, last_seen = C, sent = sent, has_local = true, pages_apart = 9 })
        ):to_be("stay")
        expect(
            Choice.decide({ server_start = B, last_seen = C, sent = sent, has_local = true, pages_apart = 9 })
        ):to_be("stay")
        -- a range from the card with our start in it is our echo too
        expect(Choice.decide({
            server_start = "/6/12!,/2/4/20/1:40,/2/4/22/1:0",
            last_seen = C,
            sent = sent,
            has_local = true,
            pages_apart = 9,
        })):to_be("stay")
    end)

    it("the position we agreed on last is no news", function()
        expect(
            Choice.decide({ server_start = C, last_seen = C, sent = {}, has_local = true, pages_apart = 30 })
        ):to_be("stay")
    end)

    it("test_phone_moved_asks", function()
        expect(Choice.decide({
            server_start = C,
            last_seen = B,
            sent = { A, B },
            has_local = true,
            pages_apart = 30,
        })):to_be("ask")
        -- never agreed on anything yet, and the book has a place here
        expect(Choice.decide({ server_start = C, sent = {}, has_local = true, pages_apart = 2 })):to_be("ask")
    end)

    it("test_backwards_asks_too", function()
        -- the phone went back to the start: the distance is what counts, not the direction
        expect(Choice.decide({
            server_start = A,
            last_seen = C,
            sent = { C },
            has_local = true,
            pages_apart = 25,
        })):to_be("ask")
    end)

    it("test_same_page_stays", function()
        expect(
            Choice.decide({ server_start = C, last_seen = B, sent = {}, has_local = true, pages_apart = 0 })
        ):to_be("stay")
        expect(
            Choice.decide({ server_start = C, last_seen = B, sent = {}, has_local = true, pages_apart = 1 })
        ):to_be("stay")
    end)

    it("is_news: moved by someone else since we last agreed", function()
        expect(Choice.is_news(C, B, { A })):to_be(true)
        expect(Choice.is_news(C, C, {})):to_be(false)
        expect(Choice.is_news(A, B, { A })):to_be(false)
        expect(Choice.is_news(nil, B, {})):to_be(false)
    end)

    it("test_sent_keeps_last_20", function()
        local sent = {}
        for i = 1, 25 do
            sent = Choice.remember_sent(sent, "/6/2!/4/2/1:" .. i)
        end
        expect(#sent):to_be(20)
        expect(sent[1]):to_be("/6/2!/4/2/1:6")
        expect(sent[20]):to_be("/6/2!/4/2/1:25")
        -- sent again: it moves to the end, no double
        sent = Choice.remember_sent(sent, "/6/2!/4/2/1:6")
        expect(#sent):to_be(20)
        expect(sent[20]):to_be("/6/2!/4/2/1:6")
        expect(sent[1]):to_be("/6/2!/4/2/1:7")
        -- kept as starts: a range goes in as its start
        sent = Choice.remember_sent({}, "/6/12!,/2/4/20/1:40,/2/4/22/1:0")
        expect(sent):to_equal({ B })
    end)
end)

describe("Choice with LitRes's points", function()
    local AT, ELSEWHERE = "/1/5/3/82/1.55", "/1/6/6/115/3.381"

    it("an FB3 path is a place like a CFI", function()
        expect(Choice.is_news(AT, AT, {})):to_be(false)
        expect(Choice.is_news(ELSEWHERE, AT, {})):to_be(true)
        expect(Choice.is_news(ELSEWHERE, nil, { ELSEWHERE })):to_be(false)
        expect(Choice.decide({ server_start = AT, has_local = false })):to_be("go")
        expect(Choice.decide({ server_start = ELSEWHERE, last_seen = AT, has_local = true, pages_apart = 9 })):to_be(
            "ask"
        )
        expect(Choice.remember_sent({}, AT)):to_equal({ AT })
        expect(Choice.decide({ server_start = "rubbish", has_local = false })):to_be("stay")
    end)
end)

describe("Position", function()
    it("keeps the place, the percent, the CFI and the time; the percent within 0..100", function()
        local p = Position.new({ xpointer = "/body/DocFragment[2]/body/p/text().3", percent = 140, at = 5 })
        expect(p.percent):to_be(100)
        expect(p.xpointer):to_be("/body/DocFragment[2]/body/p/text().3")
        expect(p.at):to_be(5)
        expect(Position.new({ percent = -3 }).percent):to_be(0)
        expect(Position.new({ percent = 17.6 }).percent):to_be(17.6)
        local c = Position.new({ cfi = { start = A, end_ = B } }).cfi
        expect(c):to_equal({ start = A, end_ = B })
    end)
end)
