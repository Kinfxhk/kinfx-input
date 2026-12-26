-- KINFX v0.5 association phrases 聯想 (Windows-style).
--
-- After a single Chinese character is picked (digit / Enter), show follow-up
-- words keyed by that character: 我 → 同 講 望 … (suffix only; picking appends
-- to the already-committed character). Suffixes live in the native kinfx_assoc
-- table; Lua only encodes the character's code point to its lookup code
-- (hex 0-f → a-p) and drives the menu.
--
-- Key rules measured on the user's MS Quick:
--   Shift+digit picks (exclam at numbersign … = 1-9); a plain digit types the
--   digit and closes; Space pages and is swallowed; Esc / BackSpace / Enter /
--   Left Shift close without deleting; letters close and start a new code;
--   punctuation closes and types. No chaining after a pick.
--
-- Components:
--   assoc_keys       — processor (before selector): open on a one-char pick,
--                      then handle the association menu keys.
--   assoc_translator — yields the suffix candidates for tag kinfx_assoc.

local kAccepted = 1
local kNoop = 2

local function config_bool(config, path, default)
  local v = config:get_bool(path)
  if v == nil then
    return default
  end
  return v
end

local function config_int(config, path, default)
  local v = config:get_int(path)
  if v == nil or v < 1 then
    return default
  end
  return v
end

local function new_memory(env, ns)
  local ok, mem = pcall(function()
    return Memory(env.engine, Schema(ns))
  end)
  if ok then
    return mem
  end
  return nil
end

local function has_exact(mem, code)
  if not mem then
    return false
  end
  local ok, hit = pcall(function()
    return mem:dict_lookup(code, false, 1)
  end)
  return ok and hit and true or false
end

-- hex 0-f -> a-p
local function encode_char(ch)
  local b1 = ch:byte(1)
  local cp
  if b1 < 0x80 then
    cp = b1
  elseif b1 < 0xE0 then
    cp = ((b1 - 0xC0) * 0x40) + (ch:byte(2) - 0x80)
  elseif b1 < 0xF0 then
    cp = ((b1 - 0xE0) * 0x1000) + ((ch:byte(2) - 0x80) * 0x40) + (ch:byte(3) - 0x80)
  else
    cp = ((b1 - 0xF0) * 0x40000) + ((ch:byte(2) - 0x80) * 0x1000)
      + ((ch:byte(3) - 0x80) * 0x40) + (ch:byte(4) - 0x80)
  end
  local hex = string.format("%x", cp)
  local out = {}
  for i = 1, #hex do
    out[#out + 1] = string.char(97 + tonumber(hex:sub(i, i), 16))
  end
  return table.concat(out)
end

local function utf8_count(s)
  local _, n = s:gsub("[^\128-\193]", "")
  return n
end

local function decode_first_cp(ch)
  local b1 = ch:byte(1)
  if not b1 then return 0 end
  if b1 < 0x80 then
    return b1
  elseif b1 < 0xE0 then
    return ((b1 - 0xC0) * 0x40) + ((ch:byte(2) or 0x80) - 0x80)
  elseif b1 < 0xF0 then
    return ((b1 - 0xE0) * 0x1000) + (((ch:byte(2) or 0x80) - 0x80) * 0x40) + ((ch:byte(3) or 0x80) - 0x80)
  else
    return ((b1 - 0xF0) * 0x40000) + (((ch:byte(2) or 0x80) - 0x80) * 0x1000)
      + (((ch:byte(3) or 0x80) - 0x80) * 0x40) + ((ch:byte(4) or 0x80) - 0x80)
  end
end

local function is_single_cjk(s)
  if not s or s == "" then
    return false
  end
  if utf8_count(s) ~= 1 then
    return false
  end
  return decode_first_cp(s) >= 0x3400
end

local function page_size_of(env)
  local n = env.engine.schema.page_size
  if not n or n < 1 then
    return 9
  end
  return n
end

local function page_start_of(seg, ps)
  local idx = seg.selected_index or 0
  if idx < 0 then
    idx = 0
  end
  return idx - (idx % ps)
end

local function is_multi_page(seg, ps)
  return seg:get_candidate_at(ps) ~= nil
end

local function is_last_page(seg, ps)
  local start = page_start_of(seg, ps)
  return seg:get_candidate_at(start + ps) == nil
end

local function last_page_start(seg, ps)
  local i = 0
  local guard = 0
  while guard < 400 and seg:get_candidate_at(i + ps) do
    i = i + ps
    guard = guard + 1
  end
  return i
end

local function assoc_active(ctx)
  local comp = ctx.composition
  if not comp or comp:empty() then
    return false
  end
  local seg = comp:back()
  return seg and seg:has_tag("kinfx_assoc") or false
end

local function close_assoc(env, ctx)
  if env then
    env.assoc_navigated = false
  end
  ctx:set_property("kinfx_assoc_code", "")
  ctx:set_property("kinfx_assoc_rearm", "")
  local comp = ctx.composition
  if comp and not comp:empty() then
    local seg = comp:back()
    if seg and seg:has_tag("kinfx_assoc") then
      local prev = env and env.rearming or false
      if env then env.rearming = true end
      pcall(function() comp:pop_back() end)
      if env then env.rearming = prev end
    end
  end
end

local function open_assoc(env, ctx, ch)
  -- Confirming a candidate may only select a prefix, leaving the suffix in
  -- composition. A zero-length placeholder is valid only after the native
  -- commit has cleared BOTH input and segments; otherwise caret_pos=0 would
  -- leave old segment ranges indexing an empty composition input.
  env.assoc_navigated = false
  local comp = ctx.composition
  if (ctx.input or "") ~= "" or not comp or not comp:empty() then
    return false
  end
  local code = encode_char(ch)
  if not has_exact(env.mem, code) then
    return false
  end
  local seg = Segment(0, 0)
  seg.tags = Set({ "kinfx_assoc", "placeholder" })
  env.rearming = true
  local ok = pcall(function()
    comp:push_back(seg)
    ctx:set_property("kinfx_assoc_code", code)
    ctx:set_property("kinfx_assoc_rearm", "1")
    -- Fire update_notifier to re-translate the placeholder. refresh_non_confirmed
    -- would CLEAR the composition (dropping the segment); setting caret_pos
    -- re-fires the update notifier without clearing.
    ctx.caret_pos = 0
  end)
  env.rearming = false
  return ok
end

-- ---------------------------------------------------------------- translator

local function translator_init(env)
  env.mem = new_memory(env, "kinfx_assoc")
  env.max = config_int(env.engine.schema.config, "association/max", 54)
end

local function translator_func(input, seg, env)
  if not seg:has_tag("kinfx_assoc") then
    return
  end
  local ctx = env.engine.context
  local code = ctx:get_property("kinfx_assoc_code") or ""
  if code == "" or not env.mem then
    return
  end
  pcall(function()
    if env.mem:dict_lookup(code, false, env.max) then
      local n = 0
      for entry in env.mem:iter_dict() do
        yield(Candidate("phrase", seg.start, seg._end, entry.text, ""))
        n = n + 1
        if n >= env.max then
          break
        end
      end
    end
  end)
end

-- ---------------------------------------------------------------- processor

local SHIFT_DIGIT = {
  exclam = 1,
  at = 2,
  numbersign = 3,
  dollar = 4,
  percent = 5,
  asciicircum = 6,
  ampersand = 7,
  asterisk = 8,
  parenleft = 9,
}

local function processor_init(env)
  local config = env.engine.schema.config
  env.enable = config_bool(config, "association/enable", true)
  env.mem = new_memory(env, "kinfx_assoc")
  if not env.enable then
    return
  end
  -- Weasel clears the composition after a commit (the TSF composition ends),
  -- which drops the placeholder segment. Like librime-predict, put it back on
  -- every update while the association is armed (kinfx_assoc_code set) and
  -- nothing is being composed. Every closing path clears kinfx_assoc_code.
  -- Every committed suffix ends its association, regardless of which key
  -- representation or native selection path caused the commit. Disarm before
  -- native Clear/update can resurrect the old placeholder.
  -- Only native ordinary 1–2-code clicks need the deferred opening below;
  -- keyboard ordinary picks already open after confirming the selection.
  env.click_commit_conn = env.engine.context.commit_notifier:connect(function(ctx)
    if assoc_active(ctx) then
      env.assoc_navigated = false
      ctx:set_property("kinfx_assoc_code", "")
      ctx:set_property("kinfx_assoc_rearm", "")
      return
    end
    if ctx:get_property("kinfx_candidate_click") ~= "1" then
      return
    end
    if #(ctx.input or "") <= 2 then
      local text = ctx:get_commit_text()
      if is_single_cjk(text) then
        env.clicked_char = text
      end
    end
  end, 0)
  env.update_conn = env.engine.context.update_notifier:connect(function(ctx)
    if env.clicked_char then
      local ch = env.clicked_char
      env.clicked_char = nil
      open_assoc(env, ctx, ch)
      return
    end
    if env.rearming then
      return
    end
    local code = ctx:get_property("kinfx_assoc_code") or ""
    if code == "" or (ctx.input or "") ~= "" then
      return
    end
    local comp = ctx.composition
    if comp and not comp:empty() then
      return
    end
    -- Only Weasel's one clear right after the pick may re-arm. A later clear
    -- is a focus change: reopening then left the list floating over other apps.
    if ctx:get_property("kinfx_assoc_rearm") ~= "1" then
      ctx:set_property("kinfx_assoc_code", "")
      return
    end
    ctx:set_property("kinfx_assoc_rearm", "")
    env.rearming = true
    pcall(function()
      local seg = Segment(0, 0)
      seg.tags = Set({ "kinfx_assoc", "placeholder" })
      comp:push_back(seg)
      ctx.caret_pos = 0
    end)
    env.rearming = false
  end)
  env.option_conn = env.engine.context.option_update_notifier:connect(function(ctx, name)
    if name == "ascii_mode" then
      env.clicked_char = nil
      close_assoc(env, ctx)
    elseif name == "full_shape" and assoc_active(ctx) and (ctx:get_property("kinfx_assoc_code") or "") ~= "" then
      -- Width toggle refreshes unconfirmed segments; allow the active association
      -- placeholder to survive repeated Shift+Space round-trips.
      ctx:set_property("kinfx_assoc_rearm", "1")
    end
  end, 0)
end

local function processor_fini(env)
  if env.click_commit_conn then
    env.click_commit_conn:disconnect()
  end
  if env.update_conn then
    env.update_conn:disconnect()
  end
  if env.option_conn then
    env.option_conn:disconnect()
  end
end

local function handle_pick(env, ctx, repr)
  local digit = repr:match("^([1-9])$") or repr:match("^KP_([1-9])$")
  local is_return = repr == "Return" or repr == "KP_Enter"
  if not digit and not is_return then
    return kNoop
  end
  if not ctx:has_menu() then
    return kNoop
  end
  -- Only a plain Windows pick (1-2 letter code) opens it, never a held
  -- phrase / English run (3+ letters).
  if #(ctx.input or "") > 2 then
    return kNoop
  end
  local seg = ctx.composition and ctx.composition:back() or nil
  if not seg then
    return kNoop
  end
  local ps = page_size_of(env)
  local start = page_start_of(seg, ps)
  local index = start
  if digit then
    local dnum = tonumber(digit)
    if not dnum or dnum > ps then
      return kNoop
    end
    index = start + dnum - 1
  else
    index = seg.selected_index or start
    if index < start then
      index = start
    end
  end
  local cand = seg:get_candidate_at(index)
  if not cand or not cand.text or not is_single_cjk(cand.text) then
    return kNoop
  end
  seg.selected_index = index
  ctx:confirm_current_selection()
  env.assoc_navigated = false
  open_assoc(env, ctx, cand.text)
  return kAccepted
end

local function pick_assoc(env, ctx, seg, index)
  local cand = seg:get_candidate_at(index)
  if cand and cand.text then
    seg.selected_index = index
    ctx:confirm_current_selection()
  end
  close_assoc(env, ctx)
  return kAccepted
end

local function shift_slot(key, repr)
  local base = repr:match("^Shift%+(%a+)$") or repr
  local d = base and SHIFT_DIGIT[base] or nil
  if d then
    return d
  end
  if key:shift() then
    local kc = key.keycode
    if kc >= 0x31 and kc <= 0x39 then
      return kc - 0x30
    end
    if kc >= 0xffb1 and kc <= 0xffb9 then
      return kc - 0xffb0
    end
    if kc == 0x28 then
      return 9
    end
  end
  return nil
end

local ASSOC_CLOSE_PASS = {
  Home = true, End = true, Delete = true, Insert = true,
  KP_Add = true, KP_Subtract = true, KP_Multiply = true,
  KP_Divide = true, KP_Decimal = true,
}

local function handle_assoc(env, ctx, key, repr)
  local seg = ctx.composition:back()
  local ps = page_size_of(env)

  -- Shift+digit picks the suffix, including slot 9 when paren_pick lets Shift+9
  -- through (english_mix otherwise types （). Respect page_size and short pages:
  -- out-of-range symbols close association and pass through instead of eating input.
  local d = shift_slot(key, repr)
  if d then
    local start = page_start_of(seg, ps)
    if d > ps or not seg:get_candidate_at(start + d - 1) then
      close_assoc(env, ctx)
      return kNoop
    end
    return pick_assoc(env, ctx, seg, start + d - 1)
  end

  -- Plain digit (main row or keypad) types the digit and closes.
  local digit = repr:match("^([0-9])$") or repr:match("^KP_([0-9])$")
  if digit then
    close_assoc(env, ctx)
    env.engine:commit_text(digit)
    return kAccepted
  end

  -- Esc closes the association list without touching text.
  if repr == "Escape" then
    env.assoc_navigated = false
    close_assoc(env, ctx)
    return kAccepted
  end
  -- BackSpace: if the user hasn't explicitly browsed the association list,
  -- close it and let BackSpace immediately delete the mistyped character
  -- (one-press touch-typing fix instead of requiring two BackSpaces).
  if repr == "BackSpace" then
    local browsed = env.assoc_navigated
    env.assoc_navigated = false
    close_assoc(env, ctx)
    return browsed and kAccepted or kNoop
  end
  -- Tab / Shift+Tab: close the association list and pass through to the app
  -- so spreadsheet cells, forms, and autocomplete never get blocked.
  if repr == "Tab" or repr == "Shift+Tab" or repr == "ISO_Left_Tab" then
    env.assoc_navigated = false
    close_assoc(env, ctx)
    return kNoop
  end
  -- Cyclic paging for association candidates: schema sets menu/page_down_cycle
  -- false so normal Quick codes wrap through win_quick's hot page, while
  -- win_quick skips kinfx_assoc. Wrap last -> first and first -> last here.
  if repr == "Page_Down" or repr == "Next" or repr == "equal"
      or repr == "Right" or repr == "KP_Right" then
    if not is_multi_page(seg, ps) then
      return kAccepted
    end
    env.assoc_navigated = true
    if is_last_page(seg, ps) then
      seg.selected_index = 0
      return kAccepted
    end
    return kNoop
  end
  if repr == "Page_Up" or repr == "Prior" or repr == "minus"
      or repr == "Left" or repr == "KP_Left" then
    if not is_multi_page(seg, ps) then
      return kAccepted
    end
    env.assoc_navigated = true
    if page_start_of(seg, ps) == 0 then
      seg.selected_index = last_page_start(seg, ps)
      return kAccepted
    end
    return kNoop
  end
  -- Track explicit navigation inside association list so Return confirms
  -- whichever candidate the user navigated to (including slot 0 on any page).
  if repr == "Up" or repr == "Down" then
    if seg:get_candidate_at(1) ~= nil then
      env.assoc_navigated = true
    end
    return kNoop
  end
  -- Enter closes and still reaches the app as a newline when the highlight
  -- has not moved (vd1 Return). After Up/Down (or Left/Right/Page navigation)
  -- the highlighted suffix is selected, including slot 0 and the 9th candidate.
  if repr == "Return" or repr == "KP_Enter" then
    local start = page_start_of(seg, ps)
    local idx = seg.selected_index or start
    local moved = env.assoc_navigated or idx ~= start
    env.assoc_navigated = false
    if moved and idx >= 0 then
      return pick_assoc(env, ctx, seg, idx)
    end
    close_assoc(env, ctx)
    return kNoop
  end

  -- Letters (lower or upper) and navigation/operator keys close association cleanly.
  if repr:match("^[A-Za-z]$") or ASSOC_CLOSE_PASS[repr] then
    close_assoc(env, ctx)
    return kNoop
  end

  -- Punctuation closes and types.
  if repr == "comma" or repr == "period" then
    close_assoc(env, ctx)
    return kNoop
  end

  -- Space is mapped to Page_Down by key_binder before this processor; swallow.
  if repr == "space" then
    return kAccepted
  end

  return kNoop
end

local function processor_func(key, env)
  if not env.enable then
    return kNoop
  end
  if key:release() or key:ctrl() or key:alt() or key:super() then
    return kNoop
  end
  local ctx = env.engine.context
  local repr = key:repr()
  local kc = key.keycode
  if kc == 0xffe1 or kc == 0xffe2 then
    return kNoop
  end
  if assoc_active(ctx) then
    ctx:set_property("kinfx_assoc_rearm", "") -- front ends without the post-pick clear
    return handle_assoc(env, ctx, key, repr)
  end
  if (ctx:get_property("kinfx_assoc_code") or "") ~= "" then
    ctx:set_property("kinfx_assoc_code", "") -- stale arm: never reopen later
    ctx:set_property("kinfx_assoc_rearm", "")
  end
  return handle_pick(env, ctx, repr)
end

return {
  processor = { init = processor_init, func = processor_func, fini = processor_fini },
  translator = { init = translator_init, func = translator_func },
}
