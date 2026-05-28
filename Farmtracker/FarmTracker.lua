--[[
    FarmTracker v4.0 — Dark Mythril HUD
    Windower 4 addon

    Commands:
        //ft show/hide          - Toggle overlay
        //ft reset              - Reset session
        //ft save               - Save log to file
        //ft report             - Print to chat
        //ft move <x> <y>       - Move HUD
        //ft price <item> <val> - Set item price
        //ft prices             - List prices
]]

_addon.name     = 'FarmTracker'
_addon.author   = 'Pengo'
_addon.version  = '4.0.0'
_addon.commands = {'farmtracker', 'ft'}

texts     = require('texts')
images    = require('images')
resources = require('resources')

------------------------------------------------------------
-- Settings (prices stored separately in plain text file)
------------------------------------------------------------
-- Store settings in a simple plain text file — no XML, no corruption ever
local SETTINGS_FILE = windower.addon_path .. 'data/ft_settings.cfg'

local function load_settings()
    local s = { visible=true, x=20, y=100 }
    local f = io.open(SETTINGS_FILE, 'r')
    if not f then return s end
    for line in f:lines() do
        local k, v = line:match('^(%w+)=(.+)$')
        if k == 'visible' then s.visible = (v == 'true')
        elseif k == 'x'   then s.x = tonumber(v) or 20
        elseif k == 'y'   then s.y = tonumber(v) or 100
        end
    end
    f:close()
    return s
end

local function save_settings(s)
    os.execute('mkdir "' .. windower.addon_path .. 'data" 2>nul')
    local f = io.open(SETTINGS_FILE, 'w')
    if not f then return end
    f:write('visible=' .. tostring(s.visible) .. '\n')
    f:write('x=' .. tostring(s.x) .. '\n')
    f:write('y=' .. tostring(s.y) .. '\n')
    f:close()
end

local settings = load_settings()
settings.prices = {}

-- Prices file path (plain text, immune to XML corruption)
local PRICES_FILE = windower.addon_path .. 'data/prices.cfg'

local function load_prices()
    local prices = {}
    local f = io.open(PRICES_FILE, 'r')
    if not f then return prices end
    for line in f:lines() do
        -- Format: "item name=value"
        local name, val = line:match('^(.+)=(%d+)%s*$')
        if name and val then
            prices[name:lower()] = tonumber(val)
        end
    end
    f:close()
    return prices
end

local function save_prices(prices)
    os.execute('mkdir "' .. windower.addon_path .. 'data" 2>nul')
    local f = io.open(PRICES_FILE, 'w')
    if not f then
        windower.add_to_chat(167, '[FarmTracker] Error: could not save prices.')
        return
    end
    for name, val in pairs(prices) do
        f:write(name .. '=' .. tostring(val) .. '\n')
    end
    f:close()
end

-- Load prices into settings on startup
settings.prices = load_prices()

------------------------------------------------------------
-- Session state
------------------------------------------------------------
local session = {
    zone          = 'Unknown',
    start_time    = os.time(),
    items         = {},
    total_gil     = 0,
    kills         = 0,
    chart_history = {},
}
for i = 1,10 do session.chart_history[i] = 0 end

------------------------------------------------------------
-- Dark Mythril colour palette
------------------------------------------------------------
local C = {
    bg_panel   = {  7,  4, 14, 235 },
    bg_header  = { 13,  8, 24, 255 },
    bg_stat    = {  9,  6, 16, 255 },
    bg_chart   = {  6,  4, 16, 255 },
    bg_row_alt = { 12, 10, 26, 255 },
    bg_foot    = {  4,  2, 16, 255 },
    bg_colhead = {  5,  3, 16, 255 },
    accent_top = {120, 60, 200, 255 },
    border     = { 40, 20, 60,  255 },
    cell_div   = { 18, 12, 28,  255 },
    txt_title  = { red=210, green=170, blue=255 },
    txt_zone   = { red=160, green=130, blue=210 },
    txt_label  = { red=110, green= 90, blue=150 },
    txt_stat   = { red=200, green=170, blue=255 },
    txt_green  = { red= 68, green=230, blue=136 },
    txt_gold   = { red=240, green=185, blue= 55 },
    txt_item   = { red=190, green=160, blue=240 },
    txt_value  = { red=220, green=185, blue=255 },
    txt_dim    = { red= 55, green= 40, blue= 75 },
    txt_rank   = { red=120, green= 95, blue=165 },
    txt_foot   = { red= 85, green= 65, blue=120 },
    txt_muted  = { red= 85, green= 65, blue=120 },
    txt_badge  = { red=140, green=105, blue=210 },
    txt_white  = { red=225, green=215, blue=245 },
    bar_drop   = { 60, 25, 125, 255 },
    bar_steal  = { 85, 42, 165, 255 },
    bar_gil    = {110, 95,  30, 255 },
    chart_bar  = { 45, 22,  90, 255 },
    chart_peak = {110, 60, 175, 255 },
    xtal_fill  = { 55, 22, 118, 180 },
    xtal_edge  = {130, 82, 205, 220 },
}

local function ic(t) return t[1], t[2], t[3], t[4] end
local ASSET = windower.addon_path .. 'assets/pixel.png'

------------------------------------------------------------
-- Layout
------------------------------------------------------------
local W         = 520
local PX        = 12
local FONT      = 'Consolas'
local FS_TITLE  = 11
local FS_STAT   = 12
local FS_SMALL  = 8
local FS_ITEM   = 10

local ROW_H     = 26
local STAT_H    = 32
local CHART_H   = 0   -- chart removed
local HEADER_H  = 26
local COLHEAD_H = 16
local FOOT_H    = 16
local MAX_ITEMS = 8

------------------------------------------------------------
-- Image pool
------------------------------------------------------------
local img_pool = {}
local img_idx  = 0

local function img_reset() img_idx = 0 end

local function img_get()
    img_idx = img_idx + 1
    if not img_pool[img_idx] then
        img_pool[img_idx] = images.new({
            path = ASSET, visible = false, draggable = false,
        })
    end
    return img_pool[img_idx]
end

local function img_hide_from(n)
    for i = n, #img_pool do
        img_pool[i]:hide()
        img_pool[i]:visible(false)
    end
end

local function draw_rect(x, y, w, h, r, g, b, a)
    local img = img_get()
    img:pos(x, y)
    img:size(w, h)
    img:color(r, g, b)
    img:alpha(a or 255)
    img:show()
end

------------------------------------------------------------
-- Text pool
------------------------------------------------------------
local txt_pool = {}
local txt_idx  = 0

local function txt_reset() txt_idx = 0 end

local function txt_hide_from(n)
    for i = n, #txt_pool do
        txt_pool[i]:hide()
        txt_pool[i]:visible(false)
    end
end

local function draw_text(x, y, str, font, size, col, right_align)
    txt_idx = txt_idx + 1
    if not txt_pool[txt_idx] then
        txt_pool[txt_idx] = texts.new({
            pos     = { x=0, y=0 },
            text    = { font=font or FONT, size=size or FS_SMALL,
                        red=col.red, green=col.green, blue=col.blue, alpha=255 },
            bg      = { alpha=0 },
            padding = 0,
            draggable = false,
        })
    else
        local t = txt_pool[txt_idx]
        t:font(font or FONT)
        t:size(size or FS_SMALL)
        t:color(col.red, col.green, col.blue)
        t:alpha(255)
    end
    local t = txt_pool[txt_idx]
    if right_align then
        local char_w = (size or FS_SMALL) * 0.62
        t:pos(math.floor(x - #str * char_w), y)
    else
        t:pos(x, y)
    end
    t:text(str)
    t:show()
end

------------------------------------------------------------
-- Crystal animation
------------------------------------------------------------
local xtal_angle = 0
local xtal_imgs  = {}

local function init_crystal()
    for i = 1,5 do
        if not xtal_imgs[i] then
            xtal_imgs[i] = images.new({ path=ASSET, visible=false, draggable=false })
        end
    end
end

local function draw_crystal(cx, cy)
    local pulse = 0.6 + 0.4 * math.sin(xtal_angle * 2)
    local alpha = math.floor(180 * pulse)
    local er, eg, eb = ic(C.xtal_edge)
    local pts = {
        {cx,   cy-6, 3, 3},
        {cx-5, cy-2, 4, 3},
        {cx+3, cy-2, 4, 3},
        {cx-3, cy+2, 7, 3},
        {cx-2, cy+4, 5, 2},
    }
    for i, p in ipairs(pts) do
        xtal_imgs[i]:pos(p[1], p[2])
        xtal_imgs[i]:size(p[3], p[4])
        xtal_imgs[i]:color(er, eg, eb)
        xtal_imgs[i]:alpha(alpha)
        xtal_imgs[i]:show()
    end
end

------------------------------------------------------------
-- Helpers
------------------------------------------------------------
local function elapsed_seconds()
    return os.time() - session.start_time
end

local function format_time(secs)
    local h = math.floor(secs/3600)
    local m = math.floor((secs%3600)/60)
    local s = secs%60
    if h > 0 then return string.format('%dh %02dm %02ds',h,m,s) end
    return string.format('%dm %02ds',m,s)
end

local function gil_per_hour()
    local secs = elapsed_seconds()
    if secs < 1 then return 0 end
    return math.floor((session.total_gil/secs)*3600)
end

local function item_price(name)
    return settings.prices[name:lower()] or 0
end

local function fmt(n)
    if n <= 0 then return '0g' end
    local s = tostring(math.floor(n))
    return s:reverse():gsub('(%d%d%d)','%1,'):reverse():gsub('^,','') .. 'g'
end

local function truncate(s, max)
    if #s <= max then return s end
    return s:sub(1,max-2) .. '..'
end

local function sanitise_name(name)
    if not name then return '' end
    name = name:gsub('[^%w%s%p]', '')
    name = name:gsub('<',''):gsub('>',''):gsub('&','')
    return name:match('^%s*(.-)%s*$') or ''
end

------------------------------------------------------------
-- HUD render
------------------------------------------------------------
local function update_display()
    if not settings.visible then
        img_hide_from(1)
        txt_hide_from(1)
        for _, xi in ipairs(xtal_imgs) do xi:hide() end
        return
    end

    img_reset()
    txt_reset()

    local X    = settings.x
    local Y    = settings.y
    local y    = Y
    local halfW = math.floor(W/2)

    -- gather stats
    local secs  = elapsed_seconds()
    local gph   = gil_per_hour()
    local total_items = 0
    local sorted = {}
    for name, data in pairs(session.items) do
        if name ~= 'Gil' then total_items = total_items + data.count end
        table.insert(sorted, {
            name   = name,
            count  = data.count,
            gil    = data.total_gil,
            stolen = data.stolen or false,
        })
    end
    table.sort(sorted, function(a,b)
        if a.gil ~= b.gil then return a.gil > b.gil end
        return a.count > b.count
    end)

    -- ── Accent stripe
    draw_rect(X, y, W, 2, ic(C.accent_top))
    y = y + 2

    -- ── Header
    draw_rect(X, y, W, HEADER_H, ic(C.bg_header))
    draw_rect(X, y+HEADER_H-1, W, 1, ic(C.cell_div))
    draw_crystal(X+PX+7, y+math.floor(HEADER_H/2))
    draw_text(X+PX+18, y+7,  'FARMTRACKER', FONT, FS_TITLE, C.txt_title)
    draw_text(X+W-PX,  y+8,  'SESSION 1',   FONT, FS_SMALL, C.txt_badge, true)
    y = y + HEADER_H

    -- ── Zone
    draw_rect(X, y, W, 16, ic(C.bg_panel))
    draw_rect(X, y+15, W, 1, ic(C.cell_div))
    draw_text(X+PX, y+3, truncate(session.zone,36), FONT, FS_SMALL, C.txt_zone)
    y = y + 16

    -- ── Stats 2x2
    draw_rect(X,       y,        halfW, STAT_H, ic(C.bg_stat))
    draw_rect(X+halfW, y,        halfW, STAT_H, ic(C.bg_stat))
    draw_rect(X,       y+STAT_H, halfW, STAT_H, ic(C.bg_stat))
    draw_rect(X+halfW, y+STAT_H, halfW, STAT_H, ic(C.bg_stat))
    draw_rect(X+halfW, y, 1, STAT_H*2, ic(C.cell_div))
    draw_rect(X, y+STAT_H,   W, 1, ic(C.cell_div))
    draw_rect(X, y+STAT_H*2, W, 1, ic(C.cell_div))

    local function stat(sx, sy, label, value, vcol)
        draw_text(sx+PX, sy+4,  label, FONT, FS_SMALL, C.txt_label)
        draw_text(sx+PX, sy+15, value, FONT, FS_STAT,  vcol)
    end
    stat(X,       y,        'TIME',         format_time(secs),                          C.txt_stat)
    stat(X+halfW, y,        'GIL / HR',     fmt(gph),                                   C.txt_green)
    stat(X,       y+STAT_H, 'TOTAL GIL',    fmt(session.total_gil),                     C.txt_gold)
    stat(X+halfW, y+STAT_H, 'ITEMS / KILLS',tostring(total_items)..' / '..tostring(session.kills), C.txt_stat)
    y = y + STAT_H*2

    -- chart removed

    -- ── Column header
    draw_rect(X, y, W, COLHEAD_H, ic(C.bg_colhead))
    draw_rect(X, y+COLHEAD_H-1, W, 1, ic(C.cell_div))
    local cx_item  = X+PX+26
    local cx_qty   = X+W-160
    local cx_drop  = X+W-100
    local cx_val   = X+W-PX
    draw_text(X+PX,    y+4, '#',     FONT, FS_SMALL, C.txt_label)
    draw_text(cx_item, y+4, 'ITEM',  FONT, FS_SMALL, C.txt_label)
    draw_text(cx_qty,  y+4, 'QTY',   FONT, FS_SMALL, C.txt_label)
    draw_text(cx_drop, y+4, 'DROP%', FONT, FS_SMALL, C.txt_label)
    draw_text(cx_val,  y+4, 'VALUE', FONT, FS_SMALL, C.txt_label, true)
    y = y + COLHEAD_H

    -- ── Item rows
    local shown = 0
    for _, e in ipairs(sorted) do
        if shown >= MAX_ITEMS then break end
        local bg = (shown%2==1) and C.bg_row_alt or C.bg_panel
        draw_rect(X, y, W, ROW_H, ic(bg))

        -- rank
        draw_text(X+PX, y+8, '#'..(shown+1), FONT, FS_SMALL, C.txt_rank)

        -- dot
        local dcol = e.stolen and C.bar_steal
                  or (e.name=='Gil' and C.bar_gil or C.bar_drop)
        draw_rect(X+PX+18, y+10, 5, 5, ic(dcol))

        -- name
        draw_text(cx_item, y+8, truncate(e.name,17), FONT, FS_ITEM, C.txt_item)

        -- value bar
        local maxg = sorted[1] and sorted[1].gil or 1
        if maxg>0 and e.gil>0 then
            local pct = math.min(1, e.gil/maxg)
            local bmax = cx_qty - cx_item - 4
            draw_rect(cx_item, y+ROW_H-4, math.max(1,math.floor(bmax*pct)), 2, ic(dcol))
        end

        -- qty
        local qty_str = e.name=='Gil' and '--' or ('x'..e.count)
        draw_text(cx_qty, y+8, qty_str, FONT, FS_SMALL, C.txt_rank)

        -- drop rate
        local dstr, dcl = '--', C.txt_dim
        if e.name~='Gil' and session.kills>0 then
            local rate = math.min(999, math.floor((e.count/session.kills)*100))
            dstr = rate..'%'
            dcl  = rate>=50 and C.txt_green or (rate>=20 and C.txt_gold or C.txt_badge)
        end
        draw_text(cx_drop, y+8, dstr, FONT, FS_SMALL, dcl)

        -- value
        local vcl  = e.gil>0 and C.txt_value or C.txt_dim
        local vstr = e.gil>0 and fmt(e.gil) or '--'
        draw_text(cx_val, y+8, vstr, FONT, FS_SMALL, vcl, true)

        draw_rect(X, y+ROW_H-1, W, 1, ic(C.cell_div))
        y = y + ROW_H
        shown = shown + 1
    end

    if shown==0 then
        draw_rect(X, y, W, ROW_H, ic(C.bg_panel))
        draw_text(X+PX, y+8, 'No items tracked yet.', FONT, FS_ITEM, C.txt_muted)
        draw_rect(X, y+ROW_H-1, W, 1, ic(C.cell_div))
        y = y + ROW_H
    end

    -- ── Footer
    draw_rect(X, y, W, FOOT_H, ic(C.bg_foot))
    draw_rect(X, y, W, 1, ic(C.cell_div))
    draw_text(X+PX,    y+4, '[D] drop  [S] steal  [G] gil', FONT, FS_SMALL, C.txt_foot)
    draw_text(X+W-PX, y+4, '//ft help', FONT, FS_SMALL, C.txt_foot, true)
    y = y + FOOT_H

    -- ── Border
    local total_h = y - Y
    draw_rect(X,       Y, 1, total_h, ic(C.border))
    draw_rect(X+W-1,   Y, 1, total_h, ic(C.border))
    draw_rect(X,     y-1, W, 1,       ic(C.border))

    img_hide_from(img_idx+1)
    txt_hide_from(txt_idx+1)
end

------------------------------------------------------------
-- Register item
------------------------------------------------------------
local function register_item(name, quantity, stolen)
    name     = sanitise_name(name)
    if name=='' then return end
    quantity = quantity or 1
    stolen   = stolen or false
    local price     = item_price(name)
    local gil_value = price * quantity

    if not session.items[name] then
        session.items[name] = { count=0, total_gil=0, stolen=stolen }
    end
    session.items[name].count     = session.items[name].count + quantity
    session.items[name].total_gil = session.items[name].total_gil + gil_value
    if stolen then session.items[name].stolen = true end
    session.total_gil = session.total_gil + gil_value

    local bucket = math.min(math.floor(elapsed_seconds()/60)+1, 10)
    session.chart_history[bucket] = (session.chart_history[bucket] or 0) + gil_value

    update_display()
end

------------------------------------------------------------
-- Reset
------------------------------------------------------------
local function reset_session()
    session.start_time    = os.time()
    session.items         = {}
    session.total_gil     = 0
    session.kills         = 0
    session.chart_history = {}
    for i=1,10 do session.chart_history[i]=0 end
    update_display()
    windower.add_to_chat(207, '[FarmTracker] Session reset.')
end

------------------------------------------------------------
-- Save log
------------------------------------------------------------
local function save_log()
    local timestamp = os.date('%Y-%m-%d_%H-%M-%S')
    local zone      = session.zone
    local filename  = string.format('FarmTracker_%s_%s.log',
                        zone:gsub('[%s/\\]','_'), timestamp)
    local path      = windower.addon_path..'logs/'..filename
    os.execute('mkdir "'..windower.addon_path..'logs" 2>nul')
    local file = io.open(path,'w')
    if not file then
        windower.add_to_chat(167,'[FarmTracker] Error: could not write log.')
        return
    end
    local secs = elapsed_seconds()
    file:write('FarmTracker Session Log\n')
    file:write(string.format('Zone     : %s\n', zone))
    file:write(string.format('Date     : %s\n', os.date('%Y-%m-%d %H:%M:%S')))
    file:write(string.format('Duration : %s\n', format_time(secs)))
    file:write(string.format('Total    : %s\n', fmt(session.total_gil)))
    file:write(string.format('Gil/hr   : %s\n', fmt(gil_per_hour())))
    file:write(string.format('Kills    : %d\n', session.kills))
    file:write(string.rep('-',44)..'\n')
    file:write(string.format('%-4s %-24s %-6s %s\n','Type','Item','Count','Value'))
    file:write(string.rep('-',44)..'\n')
    local sorted = {}
    for name,data in pairs(session.items) do
        table.insert(sorted,{name=name,count=data.count,gil=data.total_gil,stolen=data.stolen})
    end
    table.sort(sorted,function(a,b) return a.gil>b.gil end)
    for _,e in ipairs(sorted) do
        local tag = e.stolen and '[S]' or (e.name=='Gil' and '[G]' or '[D]')
        file:write(string.format('%-4s %-24s %-6d %s\n', tag,e.name,e.count,fmt(e.gil)))
    end
    file:close()
    windower.add_to_chat(207,'[FarmTracker] Saved: '..filename)
end

------------------------------------------------------------
-- Print report
------------------------------------------------------------
local function print_report()
    local secs = elapsed_seconds()
    windower.add_to_chat(207,'[FarmTracker] ---- Session Report ----')
    windower.add_to_chat(207,string.format('Zone: %s | Time: %s', session.zone, format_time(secs)))
    windower.add_to_chat(207,string.format('Total: %s | Gil/hr: %s | Kills: %d',
        fmt(session.total_gil), fmt(gil_per_hour()), session.kills))
    local sorted = {}
    for name,data in pairs(session.items) do
        table.insert(sorted,{name=name,count=data.count,gil=data.total_gil})
    end
    table.sort(sorted,function(a,b) return a.gil>b.gil end)
    for _,e in ipairs(sorted) do
        windower.add_to_chat(207,string.format('  %s x%d (%s)',e.name,e.count,fmt(e.gil)))
    end
    windower.add_to_chat(207,'[FarmTracker] -----------------------')
end

------------------------------------------------------------
-- Zone change
------------------------------------------------------------
windower.register_event('zone change', function(new_zone_id)
    if session.total_gil>0 or next(session.items)~=nil then save_log() end
    local z = resources.zones[new_zone_id]
    session.zone = z and z.name or ('Zone #'..tostring(new_zone_id))
    reset_session()
    windower.add_to_chat(207,'[FarmTracker] Entered: '..session.zone)
end)

------------------------------------------------------------
-- Incoming text
------------------------------------------------------------
windower.register_event('incoming text', function(orig, modified, mode)
    if not modified or modified=='' then return end
    local text = modified

    local gil_amt = text:match('%a+ obtains (%d[%d,]*) gil%.')
    if gil_amt then
        register_item('Gil', tonumber((gil_amt:gsub(',',''))))
        return
    end
    local qty, name = text:match('%a+ obtains (%d+) (.-)%.')
    if qty and name and name~='' then
        register_item(name, tonumber(qty))
        return
    end
    name = text:match('%a+ obtains an? (.-)%.')
    if name and name~='' then register_item(name,1); return end
    name = text:match('%a+ obtains (.-)%.')
    if name and name~='' then register_item(name,1); return end

    if mode==101 and text:find('Steal') then
        name = text:match('%((.-)%)%s*$')
        if name and name~='' then register_item(name,1,true) end
    end

    local kill_text = (modified and modified~='' and modified) or (orig or '')
    if kill_text:find('defeats') and not kill_text:find('defeated by') then
        session.kills = session.kills + 1
        update_display()
    end
end)

------------------------------------------------------------
-- Prerender (crystal animation + 5s refresh)
------------------------------------------------------------
local last_render_sec = 0
windower.register_event('prerender', function()
    xtal_angle = xtal_angle + 0.04
    if xtal_angle > math.pi*2 then xtal_angle = xtal_angle - math.pi*2 end
    if settings.visible then
        draw_crystal(settings.x+PX+7, settings.y+2+math.floor(HEADER_H/2))
        local now = os.time()
        if now~=last_render_sec and now%5==0 then
            last_render_sec = now
            update_display()
        end
    end
end)

------------------------------------------------------------
-- Commands
------------------------------------------------------------
windower.register_event('addon command', function(cmd, ...)
    cmd = cmd and cmd:lower() or 'help'
    local args = {...}

    if cmd=='show' then
        settings.visible=true; save_settings(settings); update_display()
    elseif cmd=='hide' then
        settings.visible=false; save_settings(settings)
        img_hide_from(1); txt_hide_from(1)
        for _,xi in ipairs(xtal_imgs) do xi:hide() end
    elseif cmd=='reset' then
        reset_session()
    elseif cmd=='save' then
        save_log()
    elseif cmd=='report' then
        print_report()
    elseif cmd=='move' then
        local x,y = tonumber(args[1]),tonumber(args[2])
        if x and y then
            settings.x,settings.y=x,y; save_settings(settings); update_display()
            windower.add_to_chat(207,string.format('[FarmTracker] Moved to %d, %d',x,y))
        else
            windower.add_to_chat(167,'[FarmTracker] Usage: //ft move <x> <y>')
        end
    elseif cmd=='price' then
        if #args<2 then
            windower.add_to_chat(167,'[FarmTracker] Usage: //ft price <item> <value>')
            return
        end
        local value = tonumber(args[#args])
        if not value then
            windower.add_to_chat(167,'[FarmTracker] Invalid price.')
            return
        end
        table.remove(args,#args)
        local item_name = sanitise_name(table.concat(args,' '))
        if item_name=='' then
            windower.add_to_chat(167,'[FarmTracker] Invalid item name.')
            return
        end
        settings.prices[item_name:lower()]=value
        save_prices(settings.prices)
        windower.add_to_chat(207,string.format('[FarmTracker] %s = %s',item_name,fmt(value)))
        update_display()
    elseif cmd=='prices' then
        windower.add_to_chat(207,'[FarmTracker] Configured prices:')
        local any=false
        for k,v in pairs(settings.prices) do
            windower.add_to_chat(207,string.format('  %s : %s',k,fmt(v)))
            any=true
        end
        if not any then windower.add_to_chat(207,'  (none set)') end
    else
        windower.add_to_chat(207,'[FarmTracker] Commands:')
        windower.add_to_chat(207,'  //ft show/hide          - Toggle overlay')
        windower.add_to_chat(207,'  //ft reset              - Reset session')
        windower.add_to_chat(207,'  //ft save               - Save log')
        windower.add_to_chat(207,'  //ft report             - Print to chat')
        windower.add_to_chat(207,'  //ft move <x> <y>       - Reposition HUD')
        windower.add_to_chat(207,'  //ft price <item> <val> - Set item price')
        windower.add_to_chat(207,'  //ft prices             - List prices')
    end
end)

------------------------------------------------------------
-- Load / Unload
------------------------------------------------------------
windower.register_event('load', function()
    local info = windower.ffxi.get_info()
    if info then
        local z = resources.zones[info.zone]
        session.zone = z and z.name or 'Unknown'
    end
    session.start_time = os.time()
    init_crystal()
    update_display()
    windower.add_to_chat(207,'[FarmTracker] v4.0 loaded. //ft for help.')
end)

windower.register_event('unload', function()
    if session.total_gil>0 or next(session.items)~=nil then save_log() end
    img_hide_from(1)
    txt_hide_from(1)
    for _,xi in ipairs(xtal_imgs) do xi:hide() end
end)
