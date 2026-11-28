-- Unit tests for HAScreenSaverModel.lua (run with lua tests/lua/test_model.lua)

package.path = "radio-applet/HAScreenSaver/?.lua;" .. package.path
local Model = require("HAScreenSaverModel")

local passed = 0
local failed = 0

local function assertEq(actual, expected, msg)
    if actual == expected then
        passed = passed + 1
    else
        failed = failed + 1
        io.stderr:write(string.format("FAIL: %s (expected=%s, actual=%s)\n", msg, tostring(expected), tostring(actual)))
    end
end

-- 1. Time formatting (no seconds, no date)
assertEq(Model.formatTime(9, 5, false),  "09:05", "24h format zero-padded")
assertEq(Model.formatTime(22, 45, false),"22:45", "24h format evening")
assertEq(Model.formatTime(0, 7, true),   "12:07", "12h format midnight")
assertEq(Model.formatTime(13, 30, true), "1:30",  "12h format afternoon")
assertEq(Model.formatTime(12, 0, true),  "12:00", "12h format noon")

-- 2. Font & weather icon resolution
assertEq(Model.resolveFontPath("FreeSansBold"),  "fonts/FreeSansBold.ttf",  "Default font resolves")
assertEq(Model.resolveFontPath("FreeMonoBold"),  "fonts/FreeMonoBold.ttf",  "Mono font resolves")
assertEq(Model.resolveFontPath("UnknownFont"),   "fonts/FreeSansBold.ttf",  "Unknown font falls back")
assertEq(Model.resolveWeatherIconPath("partlycloudy"), "applets/HAScreenSaver/weather_partlycloudy.png", "Weather icon resolves")
assertEq(Model.resolveWeatherIconPath("bogus"), nil, "Unknown weather icon returns nil")

-- 3. Server payload parsing (up to 4 sensors + weather + alarm + alert)
local st = Model.newState()
Model.applyServerPayload(st, {
    poll_interval = 60,
    font_name     = "FreeSerifBold",
    alarm_active  = 1,
    alarm_time    = "07:00",
    weather_icon  = "rainy",
    alert_active  = 1,
    alert_text    = "Open: Front Door",
    sensors_loop  = {
        { label = "Out", value = "6.2",  unit = "°C", ok = 1 },
        { label = "In",  value = "21.5", unit = "°C", ok = 1 },
        { label = "Hum", value = "48",   unit = "%",  ok = 1 },
        { label = "CO2", value = "520",  unit = "ppm",ok = 1 },
        { label = "Extra", value = "99", unit = "",   ok = 1 },
    },
}, 10000)

assertEq(st.pollIntervalMs, 60000,              "Poll interval converted to ms")
assertEq(st.fontName,       "FreeSerifBold",    "Font updated from server")
assertEq(st.alarmActive,    true,               "Alarm active parsed")
assertEq(st.alarmTime,      "07:00",            "Alarm time parsed")
assertEq(st.weatherIcon,    "rainy",            "Weather icon parsed")
assertEq(st.alertActive,    true,               "Alert active parsed")
assertEq(st.alertText,      "Open: Front Door", "Alert text parsed")
assertEq(#st.sensors,       4,                  "Sensors capped at 4")
assertEq(st.sensors[1].slot, nil,               "Missing slot stays nil")
assertEq(Model.formatSensorDisplay(st.sensors[1]), "6.2°C", "Sensor display joins value + unit")

local stSlots = Model.newState()
Model.applyServerPayload(stSlots, {
    poll_interval = 60,
    sensors_loop = {
        { slot = 1, label = "Power", value = "-0.23", unit = "kW", ok = 1 },
        { slot = 3, label = "Out",   value = "6.2",   unit = "°C", ok = 1 },
        { slot = 4, label = "In",    value = "21.5",  unit = "°C", ok = 1 },
        { slot = 9, label = "Bad",   value = "0",     unit = "",   ok = 1 },
    },
}, 10000)
assertEq(stSlots.sensors[1].slot, 1,   "Valid slot 1 parsed")
assertEq(stSlots.sensors[2].slot, 3,   "Valid slot 3 parsed")
assertEq(stSlots.sensors[3].slot, 4,   "Valid slot 4 parsed")
assertEq(stSlots.sensors[4].slot, nil, "Out-of-range slot 9 ignored")

-- 4. Staleness expiry (zero long-term caching on radio)
local changedFresh = Model.expireIfStale(st, 10000 + 120000) -- 120s <= 150s (2.5 * 60s)
assertEq(changedFresh,       false, "Not stale within 2.5x poll interval")
assertEq(st.sensors[1].value,"6.2", "Fresh sensor retained during active window")

local changedStale = Model.expireIfStale(st, 10000 + 150001) -- > 150s
assertEq(changedStale,       true,  "Stale detected after 2.5x poll interval")
assertEq(st.sensors[1].value,"--",  "Stale sensor cleared to --")
assertEq(st.sensors[1].ok,   false, "Stale sensor marked not ok")
assertEq(st.weatherIcon,     "",    "Stale weather icon cleared")
assertEq(st.alertActive,     false, "Stale alert cleared")
assertEq(st.alertText,       "",    "Stale alert text cleared")

-- 5. Adaptive 320x240 (baby) layout math & typography hierarchy (exact v1.2.1 regression)
local lay0 = Model.computeLayout(320, 240, 0, false, false)
assertEq(lay0.scale,      1,   "320x240 scale is 1")
assertEq(lay0.topBarH,    10,  "320x240 topBarH without bar")
assertEq(lay0.sensorRows, 0,   "0 sensors uses 0 rows")
assertEq(lay0.clockFontSize, 105, "320x240 0-sensor clockFontSize preserved")

local lay2 = Model.computeLayout(320, 240, 2, true, true)
assertEq(lay2.scale,         1,   "320x240 scale is 1 with 2 sensors")
assertEq(lay2.topBarH,       28,  "320x240 topBarH with bar")
assertEq(lay2.bottomBandY,   168, "320x240 2-sensor bottomBandY preserved")
assertEq(lay2.clockFontSize, 96,  "320x240 2-sensor clockFontSize preserved")
assertEq(lay2.labelFontSize, 11,  "320x240 2-sensor labelFontSize preserved")
assertEq(lay2.valueFontSize, 28,  "320x240 2-sensor valueFontSize preserved")
assertEq(lay2.unitFontSize,  14,  "320x240 2-sensor unitFontSize preserved")
assertEq(lay2.sensorRows,    1,   "2 sensors uses 1 row")
assertEq(lay2.sensorCols,    2,   "2 sensors uses 2 cols")
assertEq(lay2.valueFontSize > lay2.unitFontSize,  true, "Temperature value font larger than unit font")
assertEq(lay2.valueFontSize > lay2.labelFontSize, true, "Temperature value font larger than label font")

local lay4 = Model.computeLayout(320, 240, 4, true, true)
assertEq(lay4.bottomBandY,   134, "320x240 4-sensor bottomBandY preserved")
assertEq(lay4.clockFontSize, 76,  "320x240 4-sensor clockFontSize preserved")
assertEq(lay4.labelFontSize, 10,  "320x240 4-sensor labelFontSize preserved")
assertEq(lay4.valueFontSize, 20,  "320x240 4-sensor valueFontSize preserved")
assertEq(lay4.unitFontSize,  12,  "320x240 4-sensor unitFontSize preserved")
assertEq(lay4.sensorRows,    2,   "4 sensors on 320x240 uses 2x2 grid rows")
assertEq(lay4.sensorCols,    2,   "4 sensors on 320x240 uses 2x2 grid cols")
assertEq(lay4.clockFontSize < lay2.clockFontSize, true, "Clock scales slightly smaller for 2x2 grid")

-- 6. Squeezebox Touch (420x272 & 480x272) and Jivelite (800x480, 1280x720, 1920x1080, 240x320)
local lay420 = Model.computeLayout(420, 272, 4, true, true)
assertEq(lay420.sensorRows, 2, "420x272 (aspect 1.54 < 1.65) uses 2x2 grid")
assertEq(lay420.topBarH < lay420.bottomBandY, true, "420x272 topBarH < bottomBandY")
assertEq(lay420.bottomBandY < 272, true, "420x272 bottomBandY < h")
assertEq(lay420.valueFontSize > lay4.valueFontSize, true, "420x272 value font scales up vs 320x240")

local layTouch = Model.computeLayout(480, 272, 4, true, true)
assertEq(layTouch.sensorRows, 1, "480x272 Touch (aspect 1.76 >= 1.65) uses 1-row 4-sensor band")
assertEq(layTouch.sensorCols, 4, "480x272 Touch uses 4 cols")
assertEq(layTouch.bottomBandY, math.floor(272 * 0.70), "480x272 Touch 1-row band gives clock more headroom")
assertEq(layTouch.clockFontSize, math.floor(272 * 0.40), "480x272 Touch clock scales for 1-row band")

local layJive800 = Model.computeLayout(800, 480, 3, true, true)
assertEq(layJive800.scale, 2, "800x480 Jivelite scale is 2")
assertEq(layJive800.sensorRows, 1, "800x480 Jivelite (aspect 1.67 >= 1.65) uses 1-row band")
assertEq(layJive800.uiFontSize, 24, "800x480 uiFontSize scales 2x")

local layJive1080 = Model.computeLayout(1920, 1080, 4, true, true)
assertEq(layJive1080.scale, 4.5, "1920x1080 Jivelite scale is 4.5")
assertEq(layJive1080.sensorRows, 1, "1920x1080 Jivelite uses 1-row 4-sensor band")
assertEq(layJive1080.topBarH < layJive1080.bottomBandY, true, "1920x1080 topBarH < bottomBandY")
assertEq(layJive1080.bottomBandY < 1080, true, "1920x1080 bottomBandY < h")
assertEq(layJive1080.valueFontSize, 108, "1920x1080 valueFontSize scales proportionally")

local layPortrait = Model.computeLayout(240, 320, 2, true, false)
assertEq(layPortrait.isPortrait, true, "240x320 detected as portrait")
assertEq(layPortrait.scale, 1, "240x320 Controller portrait scale is 1")
assertEq(layPortrait.sensorRows, 2, "240x320 2 sensors stacks into 2 full-width rows")
assertEq(layPortrait.sensorCols, 1, "240x320 2 sensors uses 1 column")
assertEq(layPortrait.cells[1].align, "row", "240x320 2 sensors uses row alignment")
assertEq(layPortrait.topBarH < layPortrait.bottomBandY, true, "240x320 topBarH < bottomBandY")

-- 6b. Portrait property & non-overlap checks across Controller (240x320), 240x360, and portrait Jivelite
local portraitSizes = {
    { 240, 320 },
    { 240, 360 },
    { 320, 480 },
    { 360, 640 },
    { 480, 800 },
}
for _, sz in ipairs(portraitSizes) do
    local pw, ph = sz[1], sz[2]
    for n = 0, 4 do
        for _, hasTopBar in ipairs({ false, true }) do
            for _, hasWeather in ipairs({ false, true }) do
                local lay = Model.computeLayout(pw, ph, n, hasTopBar, hasWeather)
                local tag = string.format("%dx%d n=%d top=%s wx=%s", pw, ph, n, tostring(hasTopBar), tostring(hasWeather))
                assertEq(lay.isPortrait, true, tag .. " isPortrait")
                local clockH = math.floor(lay.clockFontSize * 1.2 + 0.5)
                local clockTop = math.floor(lay.clockCenterY - (clockH / 2))
                local clockBot = clockTop + clockH
                assertEq(clockTop >= lay.topBarH, true, tag .. " clockTop >= topBarH")

                if hasWeather and lay.weatherCenterY then
                    local iconH = math.floor(44 * lay.scale + 0.5)
                    local wxTop = math.floor(lay.weatherCenterY - (iconH / 2))
                    local wxBot = wxTop + iconH
                    assertEq(wxTop >= clockBot, true, tag .. " weatherTop >= clockBottom")
                    if lay.bottomBandY then
                        assertEq(wxBot <= lay.bottomBandY, true, tag .. " weatherBottom <= bottomBandY")
                    else
                        assertEq(wxBot <= ph, true, tag .. " weatherBottom <= screenH")
                    end
                end

                if lay.hasBottom then
                    assertEq(lay.bottomBandY ~= nil and lay.bottomBandY < ph, true, tag .. " bottomBandY < screenH")
                    assertEq(#lay.cells, n, tag .. " emits n cells")
                    local areaTop = lay.bottomBandY + lay.areaPad
                    local areaBot = ph - lay.areaPad
                    for i = 1, #lay.cells do
                        local c = lay.cells[i]
                        assertEq(c.x >= lay.sidePad, true, tag .. " cell x >= sidePad")
                        assertEq(c.x + c.w <= pw - lay.sidePad, true, tag .. " cell right <= w - sidePad")
                        assertEq(c.y >= areaTop, true, tag .. " cell y >= areaTop")
                        assertEq(c.y + c.h <= areaBot, true, tag .. " cell bottom <= areaBot")
                        for j = i + 1, #lay.cells do
                            local c2 = lay.cells[j]
                            local noOverlap = (c.x + c.w <= c2.x) or (c2.x + c2.w <= c.x)
                                or (c.y + c.h <= c2.y) or (c2.y + c2.h <= c.y)
                            assertEq(noOverlap, true, tag .. " cells do not overlap")
                        end
                    end
                end
            end
        end
    end
end

-- 7. UTF-8 safe truncation helper & localized textual sensor payloads
assertEq(Model.utf8PopLastChar("Open"), "Ope", "utf8PopLastChar pops ASCII char")
assertEq(Model.utf8PopLastChar("Öppen"), "Öppe", "utf8PopLastChar pops ASCII trailing char after UTF-8")
assertEq(Model.utf8PopLastChar("Olå"), "Ol", "utf8PopLastChar pops full 2-byte UTF-8 char 'å'")
assertEq(Model.utf8PopLastChar("Ö"), "", "utf8PopLastChar pops single 2-byte UTF-8 char cleanly")
assertEq(Model.utf8PopLastChar(""), "", "utf8PopLastChar handles empty string")

-- Mock widthFn where every byte costs 10px, to verify UTF-8 safe boundary truncation in "Från"
local mockWidth = function(s) return #s * 10 end
assertEq(Model.truncateUtf8Text("Frånkopplad", 50, mockWidth), "Fr..", "truncateUtf8Text never splits 2-byte 'å' when adding '..'")
assertEq(Model.truncateUtf8Text("Open", 100, mockWidth), "Open", "truncateUtf8Text leaves fitting text untouched")

local stText = Model.newState()
Model.applyServerPayload(stText, {
    poll_interval = 60,
    sensors_loop  = {
        { label = "Door", value = "Öppen", unit = "", ok = 1 },
        { label = "Lock", value = "Olåst", unit = "", ok = 1 },
    },
}, 20000)
assertEq(Model.formatSensorDisplay(stText.sensors[1]), "Öppen", "Localized binary_sensor value preserved without unit")
assertEq(Model.formatSensorDisplay(stText.sensors[2]), "Olåst", "Localized lock value preserved without unit")

-- 8. v2.0.0 Appearance: hex parsing, 15 weather icons (light & dark), color presets, payload reset, layout matrix
assertEq(Model.parseHexColor("#FFFFFF", 0), 0xFFFFFFFF, "parseHexColor parses #FFFFFF")
assertEq(Model.parseHexColor("112233", 0), Model.rgba(17, 34, 51, 255), "parseHexColor parses hex without #")
assertEq(Model.parseHexColor("#aAbBcC", 0), Model.rgba(170, 187, 204, 255), "parseHexColor handles mixed case")
assertEq(Model.parseHexColor("bad", 0x123456FF), 0x123456FF, "parseHexColor falls back on invalid input")
assertEq(Model.parseHexColor("", 0x123456FF), 0x123456FF, "parseHexColor falls back on empty string")

local allWeather = {
    "sunny", "clear_night", "partlycloudy", "cloudy", "rainy", "pouring", "hail",
    "snowy", "snowy_rainy", "fog", "lightning", "lightning_rainy", "windy", "windy_variant", "exceptional"
}
for _, wk in ipairs(allWeather) do
    assertEq(Model.resolveWeatherIconPath(wk, false), "applets/HAScreenSaver/weather_" .. wk .. ".png", "Standard icon path for " .. wk)
    assertEq(Model.resolveWeatherIconPath(wk, true),  "applets/HAScreenSaver/weather_" .. wk .. "_dark.png", "Dark icon path for " .. wk)
end

local stApp = Model.newState()
Model.applyServerPayload(stApp, {
    poll_interval    = 60,
    background_style = "silver",
    weather_size     = "compact",
    label_size       = "large",
    label_bold       = 1,
    value_size       = "compact",
    clock_size       = "large",
    clock_color      = "#112233",
    label_color      = "#445566",
    sensors_loop     = {},
}, 30000)
assertEq(stApp.backgroundStyle, "silver",  "Payload sets backgroundStyle")
assertEq(stApp.weatherSize,     "compact", "Payload sets weatherSize")
assertEq(stApp.labelSize,       "large",   "Payload sets labelSize")
assertEq(stApp.labelBold,       true,      "Payload sets labelBold")
assertEq(stApp.valueSize,       "compact", "Payload sets valueSize")
assertEq(stApp.clockSize,       "large",   "Payload sets clockSize")

local colsSilver = Model.resolveColors(stApp)
assertEq(colsSilver.isLight, true, "Silver preset sets isLight=true")
assertEq(colsSilver.clock, Model.rgba(17, 34, 51, 255), "Custom clock_color overrides silver default")
assertEq(colsSilver.value, 0x161B22FF, "Unset value_color uses silver dark charcoal default")
assertEq(colsSilver.stale, 0x7A8390FF, "Silver preset provides muted stale color")

-- Wire backwards-compatibility: omitting v2.0.0 fields resets appearance cleanly to v1.5.1 defaults
Model.applyServerPayload(stApp, { poll_interval = 60, sensors_loop = {} }, 31000)
assertEq(stApp.backgroundStyle, "slate",   "Missing background_style resets to slate")
assertEq(stApp.weatherSize,     "large",   "Missing weather_size resets to large")
assertEq(stApp.labelSize,       "default", "Missing label_size resets to default")
assertEq(stApp.labelBold,       false,     "Missing label_bold resets to false")
assertEq(stApp.clockColor,      "",        "Missing clock_color resets to empty")

local colsSlate = Model.resolveColors(stApp)
assertEq(colsSlate.isLight, false,      "Slate preset is dark")
assertEq(colsSlate.clock,   0xFFFFFFFF, "Slate clock matches v1.5.1 constant")
assertEq(colsSlate.label,   0x7E8898FF, "Slate label matches v1.5.1 constant")
assertEq(colsSlate.value,   0xF5F7FAFF, "Slate value matches v1.5.1 constant")
assertEq(colsSlate.unit,    0x8E98A8FF, "Slate unit matches v1.5.1 constant")
assertEq(colsSlate.stale,   0x606875FF, "Slate stale matches v1.5.1 constant")

-- Default-equivalence & exhaustive layout safety matrix across Radio (320x240), Controller (240x320), Touch (480x272)
local testScreens = { { 320, 240 }, { 240, 320 }, { 480, 272 } }
for _, sc in ipairs(testScreens) do
    local sw, sh = sc[1], sc[2]
    local defNil = Model.computeLayout(sw, sh, 4, true, true, nil)
    local defExp = Model.computeLayout(sw, sh, 4, true, true, { labelSize = "default", valueSize = "default", clockSize = "default", weatherSize = "large" })
    local defBad = Model.computeLayout(sw, sh, 4, true, true, { labelSize = "bogus", valueSize = "bogus", clockSize = "bogus", weatherSize = "bogus" })
    assertEq(defExp.clockFontSize, defNil.clockFontSize, sw .. "x" .. sh .. " default clockFontSize matches nil")
    assertEq(defExp.labelFontSize, defNil.labelFontSize, sw .. "x" .. sh .. " default labelFontSize matches nil")
    assertEq(defExp.valueFontSize, defNil.valueFontSize, sw .. "x" .. sh .. " default valueFontSize matches nil")
    assertEq(defBad.clockFontSize, defNil.clockFontSize, sw .. "x" .. sh .. " garbage styleOpts matches nil")

    for _, lSz in ipairs({ "default", "medium", "large" }) do
        for _, vSz in ipairs({ "compact", "default", "large" }) do
            for _, cSz in ipairs({ "compact", "default", "large" }) do
                for n = 0, 4 do
                    local lay = Model.computeLayout(sw, sh, n, true, true, {
                        weatherSize = "large",
                        labelSize   = lSz,
                        valueSize   = vSz,
                        clockSize   = cSz,
                    })
                    assertEq(lay.clockFontSize >= 12, true, "clockFontSize >= 12")
                    if lay.hasBottom and lay.bottomBandY then
                        assertEq(lay.bottomBandY < sh, true, "bottomBandY < screenH")
                        if n > 0 then
                            assertEq(lay.labelFontSize >= 8,  true, "labelFontSize >= 8")
                            assertEq(lay.valueFontSize >= 12, true, "valueFontSize >= 12")
                            assertEq(lay.unitFontSize >= 9,   true, "unitFontSize >= 9")
                        end
                    end
                end
            end
        end
    end
end

-- 8. Issue #4: Slot-aware 1-row widescreen expansion + Baby (320x240) full compatibility
local baby2 = Model.computeLayout(320, 240, { { slot = 1 }, { slot = 4 } }, true, true)
assertEq(baby2.sensorRows,     1,      "Baby 2-sensor (even with slot gap 1,4) keeps 1 row")
assertEq(baby2.sensorCols,     2,      "Baby 2-sensor keeps 2 cols")
assertEq(baby2.bottomBandY,    168,    "Baby 2-sensor bottomBandY=168")
assertEq(baby2.clockFontSize,  96,     "Baby 2-sensor clockFontSize=96")
assertEq(baby2.valueFontSize,  28,     "Baby 2-sensor valueFontSize=28")
assertEq(#baby2.cells,         2,      "Baby 2-sensor emits 2 cells")
assertEq(baby2.cells[1].x,     12,     "Baby 2-sensor cell 1 x=12")
assertEq(baby2.cells[1].w,     114,    "Baby 2-sensor cell 1 w=114")
assertEq(baby2.cells[1].align, "left", "Baby 2-sensor cell 1 align=left")
assertEq(baby2.cells[2].x,     194,    "Baby 2-sensor cell 2 x=194")
assertEq(baby2.cells[2].w,     114,    "Baby 2-sensor cell 2 w=114")
assertEq(baby2.cells[2].align, "right","Baby 2-sensor cell 2 align=right")

local baby2NoWx = Model.computeLayout(320, 240, { { slot = 1 }, { slot = 3 } }, false, false)
assertEq(baby2NoWx.cells[1].w, 148, "Baby 2-sensor without weather cell 1 w=148")
assertEq(baby2NoWx.cells[2].w, 148, "Baby 2-sensor without weather cell 2 w=148")

local baby3 = Model.computeLayout(320, 240, { { slot = 1 }, { slot = 3 }, { slot = 4 } }, true, true)
assertEq(baby3.sensorRows,    2,   "Baby 3-sensor keeps 2x2 grid")
assertEq(baby3.bottomBandY,   134, "Baby 3-sensor bottomBandY=134")
assertEq(baby3.cells[1].w,    114, "Baby 3-sensor cell 1 w=114")
assertEq(baby3.cells[3].w,    114, "Baby 3-sensor cell 3 w=114")

local touch134 = Model.computeLayout(480, 272, { { slot = 1 }, { slot = 3 }, { slot = 4 } }, true, true)
assertEq(touch134.sensorRows,           1,        "480x272 [S1, none, S3, S4] uses 1 row")
assertEq(#touch134.cells,               3,        "480x272 [S1, none, S3, S4] emits 3 cells")
assertEq(touch134.cells[1].x,           14,       "480x272 S1 x=14")
assertEq(touch134.cells[1].w,           187,      "480x272 S1 widens to 187px")
assertEq(touch134.cells[1].align,       "left",   "480x272 S1 align=left")
assertEq(touch134.cells[1].sensorIndex, 1,        "480x272 S1 sensorIndex=1")
assertEq(touch134.cells[2].x,           279,      "480x272 S3 x=279")
assertEq(touch134.cells[2].w,           90,       "480x272 S3 w=90")
assertEq(touch134.cells[2].align,       "center", "480x272 S3 align=center")
assertEq(touch134.cells[3].x,           376,      "480x272 S4 x=376")
assertEq(touch134.cells[3].w,           90,       "480x272 S4 w=90")
assertEq(touch134.cells[3].align,       "right",  "480x272 S4 align=right")

local touch123 = Model.computeLayout(480, 272, { { slot = 1 }, { slot = 2 }, { slot = 3 } }, true, true)
assertEq(touch123.cells[1].w, 90,  "480x272 [S1, S2, S3, none] S1 w=90")
assertEq(touch123.cells[2].w, 90,  "480x272 [S1, S2, S3, none] S2 w=90")
assertEq(touch123.cells[3].w, 187, "480x272 [S1, S2, S3, none] S3 widens to 187px")

local pi1024 = Model.computeLayout(1024, 600, { { slot = 1 }, { slot = 3 }, { slot = 4 } }, true, true)
assertEq(pi1024.sensorRows, 1,   "1024x600 Pi display (aspect 1.71 >= 1.65) uses 1 row")
assertEq(pi1024.cells[1].w, 397, "1024x600 [S1, none, S3, S4] widens S1 to 397px")
assertEq(pi1024.cells[2].w, 191, "1024x600 [S1, none, S3, S4] S3 w=191px")
assertEq(pi1024.cells[3].w, 191, "1024x600 [S1, none, S3, S4] S4 w=191px")

local emptyAll = Model.computeLayout(1024, 600, {}, true, false)
assertEq(emptyAll.bottomBandY, nil, "All slots empty + no weather falls back to no-sensor clock")
assertEq(#emptyAll.cells,      0,   "All slots empty produces 0 cells")

local jive3 = Model.computeLayout(240, 320, { { slot = 1 }, { slot = 3 }, { slot = 4 } }, true, true)
assertEq(jive3.sensorRows, 2,   "240x320 portrait compacts 3 active sensors to 2x2")
assertEq(jive3.cells[3].w, 220, "240x320 portrait 3rd sensor spans fullW=220")

print(string.format("Lua unit tests: %d passed, %d failed", passed, failed))
if failed > 0 then
    os.exit(1)
end
