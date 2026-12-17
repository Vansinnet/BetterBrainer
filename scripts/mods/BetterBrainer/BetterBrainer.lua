local mod = get_mod("BetterBrainer")
local path = "BetterBrainer/scripts/mods/BetterBrainer/"
local settings, definitions, pacing = {}, {}, {}
local ctx = { mod = mod, settings = settings }
local local_state, active, observed_at
local sampling_service, sampling_time, sampling_ephemeral
local fast_exit_sent
local entering_frame, entering, entering_game -- input frame last checked, whether it enters a minigame, and which

function ctx.time()
    local time = Managers.time
    return time and time:has_timer("gameplay") and time:time("gameplay") or nil
end

function ctx.is_local_player(player)
    local players = Managers.player
    return player ~= nil and players ~= nil and player == players:local_player_safe(1)
end

function ctx.pacing(id)
    return pacing[id]
end

local MOVEMENT = { move = true, move_left = true, move_right = true, move_forward = true, move_backward = true }
ctx.MOVE, ctx.PRIMARY = MOVEMENT, { action_one_hold = true, interact_hold = true, jump_held = true }

-- A direction as the input service reads it: the vector for `move`, else that axis's share.
function ctx.movement(action, x, y)
    if action == "move_left" then return math.max(-x, 0) end
    if action == "move_right" then return math.max(x, 0) end
    if action == "move_forward" then return math.max(y, 0) end
    if action == "move_backward" then return math.max(-y, 0) end
    return Vector3(x, y, 0)
end

-- Which setup receipts of a client minigame arrived since our own start (Drill, Frequency); `foreign` marks another
-- player's session. A session reset drops the minigame's entry, any other reset all of them.
local SESSION_RESETS = { session_end = true, session_changed = true, ownership_changed = true, inactive = true }
function ctx.openings(class)
    local openings = setmetatable({}, { __mode = "k" })
    local function opening(mg)
        local receipt = openings[mg] or {}
        openings[mg] = receipt
        return receipt
    end
    local function clear(mg, reason)
        if reason == "identity" then return end
        if not SESSION_RESETS[reason] then table.clear(openings) elseif mg then openings[mg] = nil end
    end
    mod:hook_safe(class, "start", function(self, player)
        if ctx.is_local_player(player) then
            if openings[self] and openings[self].foreign then openings[self] = nil end
            opening(self).started = true
        elseif player or not ctx.session_valid(self) then
            openings[self] = { foreign = true }
        end
    end)
    return openings, opening, clear
end

-- The server hands extension n the level seed + n (minigame_system.lua:30-71) and syncs no seed to clients. A client
-- registers the same level units in the same order, so it counts from the same level seed.
local next_seeds = setmetatable({}, { __mode = "k" }) -- MinigameSystem -> seed its next extension gets
local initial_seeds = setmetatable({}, { __mode = "k" }) -- MinigameExtension -> its first seed

function ctx.initial_seed(extension)
    return extension and initial_seeds[extension]
end

mod:hook_safe("MinigameSystem", "init", function(self, context, system_init_data)
    local seed = system_init_data and system_init_data.level_seed
    next_seeds[self] = type(seed) == "number" and seed or nil
end)
mod:hook_safe("MinigameSystem", "on_add_extension", function(self, world, unit)
    local seed = next_seeds[self]
    if not seed then return end
    local extension = self._unit_to_extension_map[unit]
    if extension then initial_seeds[extension] = seed end
    next_seeds[self] = seed + 1
end)

-- While input frames arrive late, the server keeps running an older input frame (authoritative_player_input_
-- handler.lua:124-136,153-157: after a miss it can keep the last frame received before the miss even while it
-- receives and acknowledges later, already-late frames). A direction run that way moves Search or Drill again
-- after the 0.25 s repeat delay, past a position the client already saw confirmed, and a late press can run
-- after it. The server's state for this player reports, per simulated frame, whether that frame's own input
-- had arrived (`had_received_input`, player_unit_data_extension.lua:984-991). Once the server ran its own,
-- timely input for a frame after `frame`, it can never again run input from `frame` or earlier, and every
-- minigame RPC from the frames before it was sent before that state. Local authority has no late input.
-- Returns nil only while no server state at all has been read on this handler (an unexpected engine change).
function ctx.server_ran_after(mg, frame)
    if mg._is_server or not frame then return true end
    if not ctx.state_seen then return nil end
    local timely = ctx.timely_frame
    return timely ~= nil and timely > frame
end

-- No submission while the server could still run a direction frame. Without any server state on this handler
-- (an unexpected engine change), wait one second after the last direction instead.
function ctx.movement_settled(mg, t)
    local frame = ctx.moved_frame
    if not frame or mg._is_server then return true end
    if ctx.state_seen then return ctx.timely_frame ~= nil and ctx.timely_frame > frame end
    return t ~= nil and ctx.moved_t ~= nil and t >= ctx.moved_t + 1
end

-- Record the newest fixed input frame that serialized any direction (ours or the player's).
local function track_movement(action, value)
    if MOVEMENT[action] and not sampling_ephemeral and value then
        local moving
        if type(value) == "number" then moving = value ~= 0 else moving = value.x ~= 0 or value.y ~= 0 end
        if moving then ctx.moved_frame, ctx.moved_t = ctx.input_frame, sampling_time end
    end
    return value
end

function ctx.pulse(state, ready)
    local frame = ctx.input_frame
    if not frame then return false end
    if state.frame ~= frame then
        -- Every primary alias shares one edge; the next sampled frame must release.
        local first = state.frame == nil or frame < state.frame
        state.frame, state.held = frame, not first and not state.held and ready or false
    end
    return state.held
end

local function read_setting(id, definition)
    local value = mod:get(id)
    local default = definition.default_value
    if type(value) ~= type(default) then value = default end
    if definition.range then
        if value ~= value or value == math.huge or value == -math.huge then value = default end
        value = math.max(definition.range[1], math.min(definition.range[2], math.floor(value + 0.5)))
    end
    settings[id] = value
    if id == "expedition_solve_speed" or id == "drill_solve_speed" or id == "frequency_solve_speed" then
        pacing[id] = (5 - value) / 4
    end
end

local function read_definitions(widgets)
    for i = 1, #widgets do
        local widget = widgets[i]
        if widget.sub_widgets then
            read_definitions(widget.sub_widgets)
        elseif widget.default_value ~= nil then
            definitions[widget.setting_id] = widget
            read_setting(widget.setting_id, widget)
        end
    end
end

read_definitions(mod:io_dofile(path .. "BetterBrainer_data").options.widgets)

local symbols = mod:io_dofile(path .. "symbols")(ctx)
local search = mod:io_dofile(path .. "search")(ctx)
local drill = mod:io_dofile(path .. "drill")(ctx)
local frequency = mod:io_dofile(path .. "frequency")(ctx)
local balance = mod:io_dofile(path .. "balance")(ctx)
local scan = mod:io_dofile(path .. "scan")(ctx)
local modules = { symbols, search, drill, frequency, balance, scan }
local solvers = {
    decode_symbols = symbols,
    decode_search = search,
    drill = drill,
    frequency = frequency,
    balance = balance,
}

local function end_session(reason)
    ctx.active_minigame = nil
    fast_exit_sent = nil
    local_state, observed_at = nil, nil
    if active then active.reset(reason) end
    active = nil
end

local function reset(reason)
    ctx.active_minigame = nil
    fast_exit_sent = nil
    ctx.input_frame = nil
    ctx.input_handler, ctx.state_seen, ctx.timely_frame, ctx.moved_frame, ctx.moved_t = nil, nil, nil, nil, nil
    sampling_service, sampling_time, sampling_ephemeral = nil, nil, nil
    local_state, active, observed_at = nil, nil, nil
    ctx.session_frame, ctx.session_frame_timely, ctx.consuming, entering_frame = nil, nil, nil, nil
    for i = 1, #modules do modules[i].reset(reason) end
end

local function select_session(state, frame)
    local mg = state._minigame
    local extension = mg and mg._minigame_extension
    local solver = extension and solvers[extension:minigame_type()]
    if not solver then
        if active then end_session("session_end") end
        return
    end
    if ctx.active_minigame ~= mg then
        if active then end_session("session_changed") end
        -- The server initializes the minigame in this same frame; its state reports whether it ran the frame's input.
        ctx.session_frame, ctx.session_frame_timely = frame, nil
        ctx.active_minigame, active, observed_at = mg, solver, nil
        fast_exit_sent = nil
    end
    local_state = state
end

-- Passing a minigame also requires current CSM identity on the normal explicit-owner path.
function ctx.session_valid(minigame)
    if not local_state then return false end
    local player = local_state._player
    local mg = ctx.active_minigame
    if not (ctx.is_local_player(player) and player.player_unit ~= nil and Unit.alive(player.player_unit)
        and local_state._minigame == mg and mg ~= nil
        and (minigame == nil or minigame == mg)) then return false end
    local owner = mg:player_session_id()
    if owner ~= nil then
        if owner ~= player:session_id() then return false end
        if minigame == nil then return true end
    elseif mg._is_server ~= false then
        return false
    end
    if local_state._unit ~= player.player_unit then return false end
    -- Nil-owner receipts and direct submissions require the actual current state, not retained prediction.
    local csm = ScriptUnit.has_extension(player.player_unit, "character_state_machine_system")
    return csm ~= nil and csm:current_state() == local_state
end

local function observe(t)
    if active and observed_at ~= t then
        observed_at = t
        active.observe(ctx.active_minigame, t)
    end
end

local function finish_consume(...)
    ctx.consuming = nil
    return ...
end

mod:hook_require("scripts/extension_systems/character_state_machine/character_states/player_character_state_minigame", function(State)
    mod:hook(State, "_update_input", function(func, self, t, fixed_frame, input_extension)
        local own = ctx.is_local_player(self._player)
        if own then
            select_session(self, fixed_frame)
            if ctx.session_valid() then observe(t) end
        end
        -- Solvers can tell the local player's consumed input from other callers of the minigame (Frequency's camera).
        ctx.consuming = own and self or nil
        -- Keep native input edges, dodging, animation, and weapon action ordering.
        return finish_consume(func(self, t, fixed_frame, input_extension))
    end)
    mod:hook_safe(State, "on_exit", function(self, unit, t, next_state)
        if self == local_state then end_session("session_end") end
    end)
end)

local function finish_sample(...)
    sampling_service, sampling_time, sampling_ephemeral = nil, nil, nil
    return ...
end

mod:hook_require("scripts/managers/player/player_game_states/human_input_handler", function(Handler)
    mod:hook(Handler, "pre_update", function(func, self, dt, t, input_service, ui_interaction_action)
        if not ctx.is_local_player(self._player) then
            return func(self, dt, t, input_service, ui_interaction_action)
        end
        -- Ephemeral buttons are collected in main time; solver clocks use gameplay time.
        sampling_service, sampling_time, sampling_ephemeral = input_service, ctx.time(), true
        return finish_sample(func(self, dt, t, input_service, ui_interaction_action))
    end)
    mod:hook(Handler, "fixed_update", function(func, self, dt, t, frame, input_service, yaw, pitch, roll)
        if not ctx.is_local_player(self._player) then
            return func(self, dt, t, frame, input_service, yaw, pitch, roll)
        end
        if ctx.input_handler ~= self then
            -- Frame numbers and the server's input bookkeeping belong to one handler (one game session).
            ctx.input_handler, ctx.state_seen, ctx.timely_frame, ctx.moved_frame, ctx.moved_t = self, nil, nil, nil, nil
        end
        ctx.input_frame = frame
        sampling_service, sampling_time, sampling_ephemeral = input_service, t, false
        return finish_sample(func(self, dt, t, frame, input_service, yaw, pitch, roll))
    end)
end)

local function read_state(session, id)
    return GameSession.game_object_field(session, id, "frame_index"),
        GameSession.game_object_field(session, id, "had_received_input")
end

mod:hook_require("scripts/extension_systems/unit_data/player_unit_data_extension", function(Extension)
    -- Client pre_update reads the newest server state of the local player's unit (one per server tick).
    mod:hook_safe(Extension, "_read_server_unit_data_state", function(self, t)
        local session, id = self._game_session, self._server_data_state_game_object_id
        if not session or not id or not ctx.input_handler or not ctx.is_local_player(self._player) then return end
        -- `had_received_input` comes from the player's input handler, which outlives a respawned unit.
        local ok, frame, had = pcall(read_state, session, id)
        if not ok or type(frame) ~= "number" or type(had) ~= "boolean" then return end
        ctx.state_seen = true
        if had and frame > (ctx.timely_frame or -math.huge) then ctx.timely_frame = frame end
        if frame == ctx.session_frame then ctx.session_frame_timely = had end
    end)
end)

-- The minigame an entering state initializes from its terminal (player_character_state_minigame.lua:376-402).
local function initializing_minigame(state)
    local component = state._minigame_character_state_component
    if not component or component.interface_level_unit_id == NetworkConstants.invalid_level_unit_id
        and component.interface_game_object_id == NetworkConstants.invalid_game_object_id then return nil end
    local is_level_unit = component.interface_is_level_unit
    local id = is_level_unit and component.interface_level_unit_id or component.interface_game_object_id
    local spawner = Managers.state.unit_spawner
    local terminal = spawner and spawner:unit(id, is_level_unit)
    local extension = terminal and ScriptUnit.has_extension(terminal, "minigame_system")
    return extension and extension:minigame()
end

-- The first minigame frame is sampled before the state machine initializes the minigame
-- (player_character_state_minigame.lua:138-148), so no solver owns it yet. A direction there would still reach the
-- new minigame (a Search step, a Drill selection, a Frequency change), and a late frame replays the one before it.
local function entering_minigame()
    local frame = ctx.input_frame
    if entering_frame == frame then return entering end
    entering_frame, entering, entering_game = frame, false, nil
    local players = Managers.player
    local player = players and players:local_player_safe(1)
    local unit = player and player.player_unit
    local csm = unit and Unit.alive(unit) and ScriptUnit.has_extension(unit, "character_state_machine_system")
    if csm and csm:current_state_name() == "minigame" then
        local state = csm:current_state()
        entering = state ~= nil and state:minigame() == nil
        if entering then entering_game = initializing_minigame(state) end
    end
    return entering
end

local relevant = {
    action_one_hold = true, interact_hold = true, jump_held = true,
    action_one_pressed = true,
    action_two_pressed = true,
    move = true, move_left = true, move_right = true, move_forward = true, move_backward = true,
}
local scan_actions = { action_one_pressed = true, action_one_hold = true }

local function solve_input(action, original)
    if not active and MOVEMENT[action] and not sampling_ephemeral and entering_minigame() then
        -- Drill and Search may open with a seed-predicted move; anything else gets neutral input.
        local value = entering_game and (drill.entry_input(action, entering_game, sampling_time)
            or search.entry_input(action, entering_game, sampling_time))
        if value ~= nil then return value end
        return action == "move" and Vector3(0, 0, 0) or 0
    end
    local scanning = settings.enable_auto_scan and scan_actions[action]
    if not active and not scanning then return original end
    local t = sampling_time
    if not t then return original end
    if active then
        if not ctx.session_valid() then
            end_session("ownership_changed")
        else
            local ui = Managers.ui
            if ui and ui:view_active("scanner_display_view") then
                if sampling_ephemeral then
                    if action == "action_two_pressed" and not fast_exit_sent
                        and (active == search and settings.enable_expedition_auto_solve
                            and ctx.active_minigame:is_completed()
                            or active == drill and settings.enable_drill_auto and drill.completed(ctx.active_minigame)
                            or active.cancel_requested and active.cancel_requested()) then
                        -- Skip a confirmed outro, or leave an uncertain response without retrying it.
                        fast_exit_sent = true
                        return true
                    end
                    return original
                end
                observe(t)
                return active.input(action, original, t, "input_service")
            end
            return original
        end
    end
    if scanning then return scan.input(action, original, t, "input_service") end
    return original
end

mod:hook(CLASS.InputService, "_get", function(func, self, action)
    local original = func(self, action)
    if self ~= sampling_service or self.type ~= "Ingame" or not relevant[action] then return original end
    -- Every serialized direction counts, ours or the player's, in or out of a minigame session.
    return track_movement(action, solve_input(action, original))
end)

mod.update = function(dt)
    if not mod:is_enabled() then return end
    if local_state and not ctx.session_valid() then end_session("ownership_changed") end
    local scan_enabled = settings.enable_scan or settings.enable_auto_scan
    if not scan_enabled then return end
    local t = ctx.time()
    if not t then return end
    scan.update(dt, t)
end

mod.on_setting_changed = function(id)
    local definition = definitions[id]
    if not definition then return end
    read_setting(id, definition)
    observed_at = nil
    for i = 1, #modules do
        local callback = modules[i].settings_changed
        if callback then callback(id) end
    end
end

-- Both mods automate the same input: say so when the other one is enabled too.
local function warn_if_both_enabled()
    local other = get_mod("NoBrainer")
    if other and other:is_enabled() and mod:is_enabled() then mod:warning(mod:localize("both_enabled_warning")) end
end
mod.on_all_mods_loaded = warn_if_both_enabled

mod.on_enabled = function(initial_call)
    for id, definition in pairs(definitions) do read_setting(id, definition) end
    reset("enabled")
    if not initial_call then warn_if_both_enabled() end
end

mod.on_disabled = function()
    reset("disabled")
end

mod.on_game_state_changed = function(status, name)
    if status == "exit" and name == "StateGameplay" then reset("gameplay_exit") end
end

mod.on_unload = function(exit_game)
    reset("unload")
end
