var normalizedFieldsCache = Object.create(null);

/**
 * Fold text for locale-independent application searching.
 * The signature cache below also detects metadata changes on an existing ID.
 */
function foldText(value) {
    var text = String(value === undefined || value === null ? "" : value).toLowerCase();

    try {
        if (typeof text.normalize === "function")
            text = text.normalize("NFD").replace(/[\u0300-\u036f]/g, "");
    } catch (e) {}

    return text;
}

function fieldStrings(value) {
    if (value === undefined || value === null)
        return [];

    if (typeof value === "string" || typeof value === "number")
        return [String(value)];

    if (typeof value.length === "number") {
        var out = [];
        for (var i = 0; i < value.length; i++)
            if (value[i] !== undefined && value[i] !== null)
                out.push(String(value[i]));
        return out;
    }

    return [String(value)];
}

function normalizedFields(e) {
    var key = e && e.id ? "$" + String(e.id) : "";

    var rawFields = [
        fieldStrings(e && e.name),
        fieldStrings(e && e.genericName),
        fieldStrings(e && e.comment),
        fieldStrings(e && e.keywords),
        fieldStrings(e && e.categories),
        fieldStrings(e && e.id),
        fieldStrings(e && e.startupClass)
    ];

    var signature = JSON.stringify(rawFields);

    if (key && normalizedFieldsCache[key]
            && normalizedFieldsCache[key].signature === signature)
        return normalizedFieldsCache[key].value;

    var name = foldText(e && e.name);
    var fields = [];

    for (var i = 0; i < rawFields.length; i++) {
        for (var j = 0; j < rawFields[i].length; j++) {
            var value = foldText(rawFields[i][j]);
            if (value.length > 0)
                fields.push(value);
        }
    }

    var value = { name: name, fields: fields };

    if (key)
        normalizedFieldsCache[key] = {
            signature: signature,
            value: value
        };

    return value;
}

function subsequence(needle, hay) {
    var j = 0;
    for (var i = 0; i < hay.length && j < needle.length; i++)
        if (hay[i] === needle[j]) j++;
    return j === needle.length;
}

/**
 * Exact/substring matches keep priority.
 * Multi-word queries require every token to match, possibly in different fields.
 */
function score(e, q) {
    var normalized = normalizedFields(e);

    if (normalized.name === q) return 0;
    if (normalized.name.indexOf(q) === 0) return 1;
    if (normalized.name.indexOf(q) !== -1) return 2;

    var tokens = q.split(/\s+/);
    var total = 0;

    for (var t = 0; t < tokens.length; t++) {
        var token = tokens[t];
        if (!token.length)
            continue;

        var best = 99;

        for (var i = 0; i < normalized.fields.length; i++) {
            var f = normalized.fields[i];

            if (f.indexOf(token) === 0) {
                best = 0;
                break;
            }

            if (f.indexOf(token) !== -1) {
                best = Math.min(best, 1);
            } else if (token.length > 1 && subsequence(token, f)) {
                best = Math.min(best, 2);
            }
        }

        if (best === 99)
            return 99;

        total += best;
    }

    return 3 + total;
}

function uses(usage, e) {
    if (!usage || !e || !e.id) return 0;

    var item = usage[e.id];

    if (typeof item === "number")
        return item;

    return item && typeof item.count === "number" ? item.count : 0;
}

function lastUsed(usage, e) {
    if (!usage || !e || !e.id) return 0;

    var item = usage[e.id];

    return item && typeof item === "object"
        && typeof item.lastUsed === "number"
        ? item.lastUsed
        : 0;
}

function compareUsage(a, b, usage) {
    var ac = uses(usage, a);
    var bc = uses(usage, b);

    if (ac !== bc)
        return bc - ac;

    var at = lastUsed(usage, a);
    var bt = lastUsed(usage, b);

    if (at !== bt)
        return bt - at;

    return 0;
}

function rank(entries, query, usage) {
    usage = usage || {};

    var visible = [];
    var source = entries || [];

    for (var i = 0; i < source.length; i++)
        if (source[i] && !source[i].noDisplay)
            visible.push(source[i]);

    var q = foldText(query || "").trim();

    if (q.length === 0) {
        return visible.slice().sort(function (a, b) {
            var activity = compareUsage(a, b, usage);
            if (activity !== 0)
                return activity;

            return normalizedFields(a).name.localeCompare(
                normalizedFields(b).name
            );
        });
    }

    var scored = [];

    for (var k = 0; k < visible.length; k++) {
        var s = score(visible[k], q);
        if (s < 99)
            scored.push({ e: visible[k], s: s });
    }

    scored.sort(function (a, b) {
        if (a.s !== b.s)
            return a.s - b.s;

        var activity = compareUsage(a.e, b.e, usage);
        if (activity !== 0)
            return activity;

        return normalizedFields(a.e).name.localeCompare(
            normalizedFields(b.e).name
        );
    });

    return scored.map(function (x) { return x.e; });
}
