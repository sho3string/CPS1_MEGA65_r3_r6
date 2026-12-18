-- MAME Lua script: log the 68000's ROM accesses for the cache study (doc: port memory layer design).
-- Writes trace.txt in the current folder: one line per change of 16-byte ROM line (offset >> 4),
-- and "F" at the end of every frame. Run, for example:
--   mame sf2 -rompath <roms> -video none -sound none -nothrottle -seconds_to_run 200 -autoboot_script rom_trace.lua
-- then: gcc -O2 -o cache_sim cache_sim.c && ./cache_sim trace.txt 4096 16 2 300
local cpu = manager.machine.devices[":maincpu"]
local sp = cpu.spaces["program"]
local f = io.open("trace.txt", "w")
local last = -1
local n = 0
local buf = {}
tap = sp:install_read_tap(0x000000, 0x0fffff, "romtap", function(offset, data, mask)
   local l = offset >> 4
   if l ~= last then
      last = l
      n = n + 1
      buf[n] = l
      if n >= 4096 then f:write(table.concat(buf, "\n"), "\n"); buf = {}; n = 0 end
   end
   return data
end)
local frames = 0
emu.register_frame_done(function()
   frames = frames + 1
   buf[n+1] = "F"; n = n + 1
end)
emu.add_machine_stop_notifier(function()
   if n > 0 then f:write(table.concat(buf, "\n"), "\n") end
   f:close()
end)
