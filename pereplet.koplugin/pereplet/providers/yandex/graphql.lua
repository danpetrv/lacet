-- Yandex's GraphQL, the one operation positions need. Yandex runs only the queries its own apps
-- send, compared to the byte ("Whitelist: query not found" otherwise, inside an HTTP 200), so
-- the text below is the phone app's, a constant of their protocol; the tests hold it against
-- the shared fixture tests/mock/fixtures/yandex/graphql/ProgressUpdated.graphql.
local Graphql = {}

-- luacheck: push no max line length
Graphql.PROGRESS_UPDATED =
    "mutation ProgressUpdated($textbookProgresses: [TextbookProgressUpdatedInput!], $textSerialProgresses: [TextSerialProgressUpdatedInput!], $audiobookProgresses: [AudiobookProgressUpdatedInput!], $comicbookProgresses: [ComicbookProgressUpdatedInput!]) { progressUpdated(textbookProgresses: $textbookProgresses, textSerialProgresses: $textSerialProgresses, audiobookProgresses: $audiobookProgresses, comicbookProgresses: $comicbookProgresses) { value } }"
-- luacheck: pop

-- unix time -> "2026-11-29T10:15:00.000+00:00", the form Yandex expects (UTC, milliseconds).
function Graphql.read_at(t)
    return os.date("!%Y-%m-%dT%H:%M:%S", t) .. ".000+00:00"
end

-- t: cfi = { start, end_ }, document, book, read_at (unix), session, timespent_ms.
function Graphql.progress(t)
    return {
        operationName = "ProgressUpdated",
        query = Graphql.PROGRESS_UPDATED,
        variables = {
            textbookProgresses = {
                {
                    cfi = { start = t.cfi.start, ["end"] = t.cfi.end_ or t.cfi.start },
                    consumptionType = "CONSUMPTION",
                    documentUuid = t.document,
                    uuid = t.book,
                    readAt = Graphql.read_at(t.read_at),
                    sessionId = t.session,
                    timespent = math.floor(t.timespent_ms),
                    timezoneId = "UTC",
                },
            },
        },
    }
end

return Graphql
