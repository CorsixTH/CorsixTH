--[[ Copyright (c) 2009 Peter "Corsix" Cawley

Permission is hereby granted, free of charge, to any person obtaining a copy of
this software and associated documentation files (the "Software"), to deal in
the Software without restriction, including without limitation the rights to
use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies
of the Software, and to permit persons to whom the Software is furnished to do
so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE. --]]

local pathsep = package.config:sub(1, 1)
local rnc = require("rnc")
local lfs = require("lfs")
local SDL = require("sdl")
local TH = require("TH")
local util = require("utility")

--! Layer which handles the Lua-facing side of loading and playing audio.
class "Audio"

---@class Audio
---@overload fun(app: App): Audio
local Audio = _G["Audio"] ---@type Audio

---@param app App
function Audio:Audio(app)
  self.app = app

  self.has_bg_music = false
  self.not_loaded = not app.config.audio
  self.unused_played_callback_id = 0
  self.played_sound_callbacks = {}
  self.entities_waiting_for_sound_to_be_enabled = {}
  self.midi_player = nil
  self.allowed_waveform_formats = {
    "OGG", "OPUS", "FLAC", "WV", "WAV", "WAVE",
    "MPG", "MPEG", "MP3", "MAD", "AIFF", "AIFC", "AIF"
  }
  self.allowed_instructional_formats = {
    "MID", "MIDI", "KAR", "669", "AMF", "AMS", "DBM",
    "DSM", "FAR", "GDM", "IT", "MED", "MDL", "MOD", "MOL", "MTM", "NST", "OKT", "PTM",
    "S3M", "STM", "ULT", "UMX", "WOW", "XM", "XMI"
  }
end

function Audio:clearCallbacks()
  self.unused_played_callback_id = 0
  self.played_sound_callbacks = {}
  self.entities_waiting_for_sound_to_be_enabled = {}
end

local function GetFileData(path)
  local f, e = io.open(path, "rb")
  if not f then
    return f, e
  end
  e = f:read"*a"
  f:close()
  return e
end

function Audio:init()
  self.background_playlist = {
    -- {title = "", filename = "", enabled = true, music = nil},
  }
  if self.not_loaded then
    return
  end

  -- Look for player's music directory if they asked to use it
  local music = self.app.config.play_own_music and
      self.app.config.audio_music
  local music_dir
  if music then
    music_dir = music
    if music_dir:sub(-1) ~= pathsep then
      music_dir = music_dir .. pathsep
    end
  end

  local music_array = {}
  local function musicFileTable(filename)
    filename = filename:upper()
    local t = music_array[filename]
    if t == nil then
      t = {}
      music_array[filename] = t
    end
    return t
  end

  --[[
    Find the music files on disk.
    -----------------------------

    - Will search through all the files in music_dir.
    - Adds most files supported by SDL2_mixer (regardless of local library's ability)
    - Prefers waveform audio (eg mp3) over instructional (eg midi)
    - Uses titles from MIDI.TXT if found, else the filename.
  --]]
  local midi_txt -- File name of midi.txt file, if any.
  local waveform = util.listToSet(self.allowed_waveform_formats)
  local instructional = util.listToSet(self.allowed_instructional_formats)

  local _f, _s, _v
  if music_dir then
    _f, _s, _v = lfs.dir(music_dir)
  else
    _f, _s, _v = pairs(self.app.fs:listFiles("Sound", "Midi") or {})
  end
  for file in _f, _s, _v do
    local info
    local filename, ext = file:match("^(.+)%.([^.]+)$")
    ext = ext and ext:upper()
    if waveform[ext] or instructional[ext] then
      info = musicFileTable(filename)
      -- This title might be replaced later by the midi_txt.
      info.title = filename
      -- XMI files are supported with our own conversion
      info.is_xmi = ext == "XMI"
    end
    if instructional[ext] and not music_dir then
       info.filename = table.concat({"Sound", "Midi", file}, pathsep)
    -- User supplied music file found
    elseif waveform[ext] then
      info.filename_music = music_dir .. file
    -- Waveform can overwrite instructional, but not vice versa
    elseif instructional[ext] and not info.filename_music then
      info.filename_music = music_dir .. file
    elseif ext == "TXT" and (file:sub(1, 4):upper() == "MIDI" or
                             file:sub(1, 5):upper() == "NAMES") then
      -- If it Looks like the midi.txt or equiv, then remember it for later.
      midi_txt = file
    end
  end
  -- Add music files to the playlist and set their enabled state based on previous preferences
  local disabled_tracks = self:readPlaylistPreferences()
  for _, info in pairs(music_array) do
    if not (disabled_tracks and (disabled_tracks[info.filename] or disabled_tracks[info.filename_music])) then
      info.enabled = true
    end
    self.background_playlist[#self.background_playlist + 1] = info
  end

  -- This is later. If we found a midi.txt, go through it and add the titles to the files we know
  if midi_txt then
    local data
    if music_dir then
      data = assert(GetFileData(music_dir .. midi_txt))
    else
      data = assert(self.app.fs:readContents("Sound", "Midi", midi_txt))
    end
    local i = 1
    for file, title in data:gmatch("([^\r\n\26]+).-([^\r\n\26]+)") do
      local info = musicFileTable(file:match("^(.*)%.") or file)
      if next(info) ~= nil then
        info.title = title
        info.index = i
        i = i + 1
      else
        print('Notice: Background track "'.. file ..'" named in list file, '..
              'but it does not exist.')
      end
    end
    -- Sort by midi.txt order if there is one, or by filename.
    table.sort(self.background_playlist, function(a,b) return a.index < b.index end)
  else
    table.sort(self.background_playlist, function(a,b) return a.title < b.title end)
  end
  if #self.background_playlist == 0 and self.app.good_install_folder then
    print("Notice: Audio system loaded, but found no background tracks")
    self.has_bg_music = false
  else
    self.has_bg_music = true
  end

  self:initMidiPlayer()

  local status, err = SDL.audio.init(self.app:findSoundFont())
  if not status then
    print("Notice: Audio system could not initialise (SDL error: " .. tostring(err) .. ")")
    self.not_loaded = true
    self.has_bg_music = false
    self.background_playlist = {}
    return
  end
end

function Audio:initMidiPlayer()
  if self.midi_player then
    pcall(self.midi_player.close, self.midi_player)
    self.midi_player = nil
  end

  local midi_ok, midi_player = pcall(function()
    return TH.midiPlayer(
      self.app.config.midi_api or "",
      self.app.config.midi_port,
      self.app.config.midi_sysex_master_volume,
      self.app:findSoundFont())
    end)
  if midi_ok then
    self.midi_player = midi_player
  else
    print("Failed to create midi player: " .. midi_player)
  end
end

function Audio:getMidiApiList()
  return TH.midiPlayer.getAvailableApis()
end

function Audio:getMidiPortList()
  if self.midi_player then
    return self.midi_player:portList()
  else
    return {}
  end
end

function Audio:initSpeech(speech_file)
  if self.not_loaded then
    return
  end

  local function load_sound_file(file)
    return self.app.fs:readContents("Sound", "Data", file)
  end

  speech_file = speech_file or "Sound-0.dat"
  if self.speech_file_name == speech_file then
    return
  end
  local archive_data, err = load_sound_file(speech_file)

  -- If sound file not found and language chosen is not English,
  -- maybe we can have more chance loading English sounds
  if not archive_data and speech_file ~= "Sound-0.dat" and self.app.good_install_folder then
    if self.speech_file_name == "Sound-0.dat" then
      return
    end
    print("Notice: Attempt to load English sounds as no SOUND/DATA/" .. speech_file .. " file found")
    speech_file = "Sound-0.dat"
    archive_data = load_sound_file(speech_file)
  end

  self.sound_archive = nil
  self.sound_fx = nil
  self.speech_file_name = nil

  if not archive_data then
    if self.app.good_install_folder then
      print("Notice: No sound effects as no SOUND/DATA/".. speech_file ..
          " file could be found / opened.")
      print("The reported error was: ".. err)
    end
  else
    if archive_data:sub(1, 3) == "RNC" then
      archive_data = assert(rnc.decompress(archive_data))
    end
    self.sound_archive = TH.soundArchive()
    if not self.sound_archive:load(archive_data) then
      print("Notice: No sound effects as SOUND/DATA/" .. speech_file .. " could not be loaded")
      if #self.background_playlist == 0 then
        self.not_loaded = true
      end
    else
      self.speech_file_name = speech_file
      self.sound_fx = TH.soundEffects()
      self.sound_fx:setSoundArchive(self.sound_archive)
      self:setSoundStage()
      --self:dumpSoundArchive[[E:\CPP\2K8\CorsixTH\DataRaw\Sound\]]
    end
  end
end

--! Set the visual area for sound effects playback
function Audio:setSoundStage()
  if self.sound_fx then
    local scr_w, scr_h = self.app.video:getRenderSize()
    local w, h = scr_w / 2, scr_h / 2
    self.sound_fx:setCamera(math.floor(w), math.floor(h), math.floor((w^2 + h^2)^0.5))
  end
end

function Audio:dumpSoundArchive(out_dir)
  local info,warning = io.open(out_dir .. "info.csv", "w")

  if info == nil then
    print("Error: Audio dump failed because info.csv couldn't be created and/or opened in the dump directory:" .. out_dir)
    print(warning)
    return
  end

  for i = 1, #self.sound_archive - 1 do
    local filename = self.sound_archive:getFilename(i)
    info:write(i, ",", filename, ",", self.sound_archive:getDuration(i), ",\n")
    local file = io.open(out_dir .. i .. "_" .. filename, "wb")
    if not file then
      print("Failed to create file: " .. out_dir .. i .. "_" .. filename)
    else
      file:write(self.sound_archive:getFileData(i))
      file:close()
      print("".. i .. "/" .. #self.sound_archive - 1)
    end
  end
  info:close()
  print("Sounds dumped to: " .. out_dir)
end

local wilcard_cache = {}


--- Play a sound from the sound archive.
---
--- The fields of the returned table are an implementation detail that should
--- not be used outside of the Audio class.
--- @param name (string) The name of the sound to be played. Can include wildcards (*).
--- @param where (Entity?) The entity that is the source of the sound, or nil if the audio is not positional.
--- @param is_announcement (boolean) Whether the sound is an announcement (affects volume).
--- @param played_callback (function?) A function to be called when the sound has finished playing. Can be nil.
--- @param played_callback_delay (integer?) An optional delay in milliseconds before the played_callback is called.
--- @param loops (integer?) Number of times to play the audio. -1 for infinite.
--- @param volume (number?) The volume to play it at, instead of the sound or announcement volume setting (1 is as recorded, more is louder).
--- @param pitch (number?) The frequency ratio to play it at: 1 (the default) as recorded, more is higher and faster, less is lower and slower.
--- @return (table?) # A sound table for passing into functions that act on the playing sound, or nil if there is no sound effects player.
function Audio:playSound(name, where, is_announcement, played_callback,
    played_callback_delay, loops, volume, pitch)
  local sound_fx = self.sound_fx
  if sound_fx then
    name = self:resolveFilenameWildcard(name)
    volume = volume or (is_announcement and self.app.config.announcement_volume
        or self.app.config.sound_volume)
    local x, y
    local played_callback_id = nil
    if played_callback then
      played_callback_id = self.unused_played_callback_id
      self.unused_played_callback_id = self.unused_played_callback_id + 1
      self.played_sound_callbacks[tostring(played_callback_id)] = played_callback
    end
    if where then
      local Map = cth_require("map")
      x, y = Map:WorldToScreen(where.tile_x, where.tile_y)
      local dx, dy = where.th:getPosition()
      local ui = self.app.ui
      x = x + dx - ui.screen_offset_x
      y = y + dy - ui.screen_offset_y
    end
    local handle, warning = sound_fx:play(name, volume, x, y, played_callback_id, played_callback_delay, loops,
        pitch)

    if warning then
      -- Indicates something happened
      self.app.world:gameLog("Audio:playSound - Warning: " .. warning)
    end

    return { handle = handle, played_callback_id = played_callback_id }
  end
end

--! Pause or unpause a playing sound
--!param sound (table) The `sound` table returned by `Audio:playSound`.
function Audio:togglePauseSound(sound)
  local sound_fx = self.sound_fx
  if not sound_fx then
    return
  end

  if sound and sound.handle then
    sound_fx:togglePause(sound.handle, sound.played_callback_id)
  end
end

--! Stop a playing sound.
-- A stopped sound is destroyed and cannot be resumed. The callback will be not
-- be called for the stopped sound.
--!param sound (table) The `sound` table returned by `Audio:playSound`.
function Audio:stopSound(sound)
  local sound_fx = self.sound_fx
  if not sound_fx then
    return
  end

  if sound and sound.handle then
    sound_fx:stop(sound.handle, sound.played_callback_id)
  end
end

--! Determine if a given sound is still playing
--!param sound (table) The `sound` table returned by `Audio:playSound`.
function Audio:isPlaying(sound)
  local sound_fx = self.sound_fx
  if not sound_fx then
    return
  end

  if sound and sound.handle then
    return sound_fx:isPlaying(sound.handle)
  end
  return false
end

function Audio:cacheSoundFilenamesAssociatedWithName(name)
  local list = wilcard_cache[name]
  if not list then
    local filename
    list = {}
    wilcard_cache[name] = list
    local pattern = ("^" .. name:gsub("%*",".*") .. "$"):upper()
    for i = 1, #self.sound_archive - 1 do
      filename = self.sound_archive:getFilename(i):upper()
      if filename:find(pattern) then
        list[#list + 1] = filename
      end
    end
  end
  return list
end

--! Resolves sound filename containing wildcard character from its associated variants
--!param name (string) Filename containing wildcard character to resolve
function Audio:resolveFilenameWildcard(name)
  if name:find("*", 1, true) then
    if not self.sound_archive then
      return
    end
    local list = self:cacheSoundFilenamesAssociatedWithName(name)
    name = list[1] and list[math.cosmetic_random(1, #list)]
  end
  return name
end

--[[
This function's integer array parameters for the min and max silence lengths should provide lengths
for this game's different speeds, indexed as follows:
[1] Slowest [2] Slow [3] Normal [4] Fast [5] Maximum

!param min_silence_lengths (integer array) The desired minimum silence lengths for this game's different speeds.
!param max_silence_lengths (integer array) The desired maximum silence lengths for this game's different speeds.
!param num_silences (integer) How many silence lengths should be in the returned table of generated lengths.
!return (table) A table of randomly ordered integers for the generated silence lengths.
--]]
local function getSilenceLengths(min_silence_lengths, max_silence_lengths, num_silences)
  local min_silence = min_silence_lengths[TheApp.world.tick_rate]
  local max_silence = max_silence_lengths[TheApp.world.tick_rate]

  local silences = {}
  if min_silence == max_silence then
    silences[1] = min_silence
  else
    for i = 1, num_silences do
      silences[i] = math.cosmetic_random(min_silence, max_silence)
    end
  end

  return silences
end

--[[
Plays related sounds at an entity in a random sequence, with random length silences between the sounds.

This function's integer array parameters for the min and max silence lengths should provide lengths
for this game's different speeds, indexed as follows:
[1] Slowest [2] Slow [3] Normal [4] Fast [5] Maximum Speed

!param names (string) A name pattern for the sequence of related sounds to be played for example: LAVA00*.wav
!param entity : Where the sounds will be played at, the player won't hear the sounds being played at the entity
when it isn't in their view.
!param min_silence_lengths (integer array) The desired minimum silence lengths for this game's different speeds.
!param max_silence_lengths (integer array) The desired maximum silence lengths for this game's different speeds.
!param num_silences (integer) How many different silence lengths should be used, this can be a nil parameter.
--]]
function Audio:playEntitySounds(names, entity, min_silence_lengths, max_silence_lengths, num_silences)
  if self.sound_fx then
    self:cacheSoundFilenamesAssociatedWithName(names)
    local silences = getSilenceLengths(min_silence_lengths, max_silence_lengths, num_silences)
    self:entitySoundsHandler(wilcard_cache[names], entity, silences, 1)
  end
end

local function canSoundsBePlayed()
  return TheApp.config.play_sounds and TheApp.world and not TheApp.world:isPaused()
end

--[[
Called by the above function.

This function's integer array parameters for the min and max silence lengths should provide lengths
for this game's different speeds, indexed as follows:
[1] Slowest [2] Slow [3] Normal [4] Fast [5] Maximum Speed

!param sounds (string) A name pattern for the sequence of related sounds to be played for example: LAVA00*.wav
!param entity : Where the sounds will be played at, the player won't hear the sounds being played at the entity
when it isn't in their view.
!param silences (integer array) the different pause durations to be used between the played sounds.
!param silences_pointer (integer) the index for the pause duration which should be used after this call's sound has been played.
--]]
function Audio:entitySoundsHandler(sounds, entity, silences, silences_pointer)
  if entity.playing_sounds_in_random_sequence then
    local sound_played_callback = function()
      self:entitySoundsHandler(sounds, entity, silences, silences_pointer)
    end

    if canSoundsBePlayed() then
      local Map = cth_require("map")
      local x, y = Map:WorldToScreen(entity.tile_x, entity.tile_y)
      local dx, dy = entity.th:getPosition()
      x = x + dx - self.app.ui.screen_offset_x
      y = y + dy - self.app.ui.screen_offset_y

      self.played_sound_callbacks[tostring(self.unused_played_callback_id)] = sound_played_callback
      self.sound_fx:play(sounds[math.cosmetic_random(1,#sounds)], self.app.config.sound_volume,
          x, y, self.unused_played_callback_id, silences_pointer)

      self.unused_played_callback_id = self.unused_played_callback_id + 1
      if #silences > 1 then
        silences_pointer = (silences_pointer % #silences) + 1
      end
    --If the sound can't be played now:
    else
      self.entities_waiting_for_sound_to_be_enabled[entity] = sound_played_callback
      entity:setWaitingForSoundEffectsToBeTurnedOn(true)
    end
  else
    if self.entities_waiting_for_sound_to_be_enabled[entity] then
      self.entities_waiting_for_sound_to_be_enabled[entity] = nil
    end
  end
end

function Audio:onSoundPlayed(played_callbacks_id)
  if TheApp.world ~= nil then
    if self.played_sound_callbacks[tostring(played_callbacks_id)] then
      self.played_sound_callbacks[tostring(played_callbacks_id)]()
      self.played_sound_callbacks[tostring(played_callbacks_id)] = nil
    end
  end
end

--! Returns whether the given sound (either a string or a number)
--! exists in the sound archive
--!param sound The sound to look for, either a string (name) or a
-- number (position in the list of sounds)
function Audio:soundExists(sound)
  if self.sound_archive then
    return self.sound_archive:soundExists(sound)
  else
    return false
  end
end

function Audio:playRandomBackgroundTrack()
  if self.not_loaded or #self.background_playlist == 0 then
    return
  end
  local enabled = {}
  for i, info in ipairs(self.background_playlist) do
    if info.enabled then
      enabled[#enabled + 1] = i
    end
  end
  if not enabled[1] then
    return
  end
  local index = enabled[math.cosmetic_random(1, #enabled)]
  self:playBackgroundTrack(index)
end

function Audio:findIndexOfCurrentTrack()
  for i, info in ipairs(self.background_playlist) do
    if info.music == self.background_music then
      return i
    end
  end

  return 1
end

function Audio:playNextOrPreviousBackgroundTrack(direction)
  if self.not_loaded or #self.background_playlist == 0 then
    return
  end

  if not self.background_music then
    self:playRandomBackgroundTrack()
    return
  end

  local index = self:findIndexOfCurrentTrack()

  -- Find next/previous enabled track
  for i = 1, #self.background_playlist do
    local next_index = ((index + direction * i - 1) % #self.background_playlist) + 1
    if self.background_playlist[next_index].enabled then
      self:playBackgroundTrack(next_index)
      return
    end
  end
end

function Audio:playNextBackgroundTrack()
  self:playNextOrPreviousBackgroundTrack(1)
end

function Audio:playPreviousBackgroundTrack()
  self:playNextOrPreviousBackgroundTrack(-1)
end

function Audio:isPlayingWithMidiPlayer()
  return self.midi_player and type(self.background_music) == 'number'
end

--- Pause the background music, claiming it for the given owner if specified.
---
--- The music will only be paused if it is already in a playing state. The
--- ownership will also only be claimed if this call caused the music to be
--- paused.
---@see Audio.unpauseMusicIfOwned
---@see Audio.togglePauseMusic
---@param owner? any An owner token.
function Audio:pauseMusic(owner)
  if not self.background_music or self.background_paused then return end
  if self:togglePauseMusic() then
    self.pause_music_owner = owner
  end
end

--- Resume the background music if it was paused by the given owner.
---
--- Combined with pauseMusic these two methods can ensure that music paused
--- by one operation, say the pausing of the game, does not interfere with
--- music that had already been paused by another action, such as through the
--- jukebox.
---
--- Any operation which should have complete/direct control should use
---@see Audio.pauseMusic
---@see Audio.togglePauseMusic
---@param owner any Only resumes if this owner owns the pause.
function Audio:unpauseMusicIfOwned(owner)
  if self.pause_music_owner ~= owner then return end
  self.pause_music_owner = nil
  if self.background_music then
    self:togglePauseMusic()
  end
end

--- Toggle the pause state of the background music.
--- If nil is returned music might either be playing or completely stopped.
---@return boolean Whether the music is now paused after the call.
function Audio:togglePauseMusic()
  assert(self.background_music, "Trying to pause music while music is stopped")

  -- Whoever changes the pause state last owns it.
  self.pause_music_owner = nil

  local use_midi_player = self:isPlayingWithMidiPlayer()
  local status
  if self.background_paused then
    self.background_paused = nil
    if use_midi_player then
      self.midi_player:resume()
      status = true
    else
      status = SDL.audio.resumeMusic()
    end
  else
    self.background_paused = true
    if use_midi_player then
      self.midi_player:pause()
      status = true
    else
      status = SDL.audio.pauseMusic()
    end
  end

  -- NB: Explicit false check, as old C side returned nil in all cases
  if status == false then
    -- SDL doesn't seem to support pausing/resuming for this format/driver,
    -- so just stop the music instead.
    self:stopBackgroundTrack()
    self.background_paused = nil
  elseif not use_midi_player then
    -- SDL can also be odd and report music as paused even though it is still
    -- playing. If it really is paused, then there is no harm in muting it.
    -- If it wasn't really paused, then muting it is the next best thing that
    -- we can do (even though it'll continue playing).
    if self.background_paused then
      self.old_bg_music_volume = self.app.config.music_volume
      SDL.audio.setMusicVolume(0)
    else
      self.app.config.music_volume = self.old_bg_music_volume
      SDL.audio.setMusicVolume(self.old_bg_music_volume)
      self.old_bg_music_volume = nil
    end
  end
  self:notifyJukebox()
  return self.background_paused
end

--! Stops playing background music for the time being.
--! Does not affect the configuration setting play_music.
function Audio:stopBackgroundTrack()
  if self.background_paused then
    -- Resume first in order to clear the saved volume.
    self:togglePauseMusic()
  end
  SDL.audio.stopMusic()
  if self.midi_player then
    pcall(self.midi_player.stop, self.midi_player)
  end
  self.background_music = nil

  self:notifyJukebox()
end

function Audio:getFileData(index)
  local info = self.background_playlist[index]
  assert(info, "Index not valid")
  local data
  if info.filename_music then
    data = assert(GetFileData(info.filename_music))
  else
    data = assert(self.app.fs:readContents(info.filename))
  end
  if data:sub(1, 3) == "RNC" then
    data = assert(rnc.decompress(data))
  end
  return data
end

--- Clears the game pause claim on the background music.
function Audio:clearGamePauseClaim()
  self.pause_music_owner = nil
  self.background_paused = nil
end

--! Plays a given background track.
--! Playback will only start if the configuration says it's ok. (play_music = true)
--!param index Index of the track to play in the playlist.
function Audio:playBackgroundTrack(index)
  local info = self.background_playlist[index]
  assert(info, "Index not valid: " .. tostring(index))

  -- Tokenise the request for each asynchrous call to play music to handle
  -- a state change. Each call supersedes any earlier asynchronous request.
  self.background_music_request = {}
  local request = self.background_music_request

  if not self.app.config.play_music then
    return
  end

  local music = info.music
  if not music or type(music) == "number" then
    local data = self:getFileData(index)
    if info.is_xmi then
      if self.midi_player then
        local ok, err = pcall(self.midi_player.setVolume, self.midi_player, self.app.config.music_volume)
        if ok then
          ok, err = pcall(self.midi_player.playXmi, self.midi_player, data)
        end
        if not ok then
          print("Failed to play midi: " .. err)
          return
        end

        self:clearGamePauseClaim()

        -- info.music has to be equal to background_music and both values need
        -- to be truthy and unique for the jukebox to detect the track. Using
        -- the index is just a convenient way to achieve this.
        self.background_music = index
        info.music = index
        self:notifyJukebox()
        return
      end
      data = SDL.audio.transcodeXmiToMid(data)
    end

    -- Loading of music files can incur a slight pause, which is why it is
    -- done asynchronously.
    -- Someone might want to stop the player from
    -- starting to play once it's loaded though.
    self.load_music = true

    SDL.audio.loadMusicAsync(data, function(music_data, err)
      -- Ignore this result if another request has superseded it, or if the
      -- playlist entry at this index has since been replaced.
      if request ~= self.background_music_request
          or self.background_playlist[index] ~= info then
        return
      end

      if music_data == nil then
        info.enabled = false
        self:updatePlaylistPreferences()
        local name = info.filename_music or info.filename
        local msg
        if not self.warned and TheApp.ui then -- Warn once per session
          TheApp.ui:addWindow(UIInformation(TheApp.ui, {_S.errors.music}))
          self.warned = true
        end
        if err == "No SoundFonts have been requested" then
          msg = "Required soundfont is not found, please download one. A suitable soundfont is linked from the CorsixTH wiki."
        elseif err == "XMP: Unrecognized file format" or err == "ModPlug_Load failed" then
          msg = "Music format not supported for file " .. name
        else
          msg = "Could not load music file " .. name .. ". Error: " .. err
        end

        if self.app.world then self.app.world:gameLog(msg) end
        if not self.app.world or not self.app.config.debug then print(msg) end
        return
      end

      info.music = music_data
      if not self.load_music or not self.app.config.play_music then
        return
      end

      --! Attempt to play music now
      self:clearGamePauseClaim()
      assert(SDL.audio.playMusic(music_data))
      SDL.audio.setMusicVolume(self.app.config.music_volume)
      self.background_music = music_data
      self:notifyJukebox()
    end)

    return
  end
  self:clearGamePauseClaim()
  assert(SDL.audio.playMusic(music))
  SDL.audio.setMusicVolume(self.app.config.music_volume)
  self.background_music = music

  self:notifyJukebox()
end

function Audio:onMusicOver()
  if self.not_loaded or #self.background_playlist == 0 or self.background_music == nil then
    return
  end
  self:playNextBackgroundTrack()
end

function Audio:setBackgroundVolume(volume)
  if self.midi_player then
    self.app.config.music_volume = volume
    self.midi_player:setVolume(volume)
  end
  if self.background_paused then
    self.old_bg_music_volume = volume
  else
    self.app.config.music_volume = volume
    SDL.audio.setMusicVolume(volume)
  end
end

function Audio:setSoundVolume(volume)
  self.app.config.sound_volume = volume
  if self.sound_fx then
    -- Since some sounds are played automatically (using computers etc)
    -- we need to set a value on C level too.
    self.sound_fx:setSoundVolume(volume)
  end
end

function Audio:playSoundEffects(play_effects)
  self.app.config.play_sounds = play_effects
  if self.sound_fx then
    -- As above.
    self.sound_fx:setSoundEffectsOn(play_effects)
  end

  self:tellInterestedEntitiesTheyCanNowPlaySounds()
end

function Audio:tellInterestedEntitiesTheyCanNowPlaySounds()
  if not canSoundsBePlayed() then return end

  if not util.isTableEmpty(self.entities_waiting_for_sound_to_be_enabled) then
    for entity, callback in pairs(self.entities_waiting_for_sound_to_be_enabled) do
      callback()
      self.entities_waiting_for_sound_to_be_enabled[entity] = nil
    end
  end
end

function Audio:entityNoLongerWaitingForSoundsToBeTurnedOn(entity)
  self.entities_waiting_for_sound_to_be_enabled[entity] = nil
end

function Audio:setAnnouncementVolume(volume)
  self.app.config.announcement_volume = volume
end

-- search for jukebox and notify it to update its play button
function Audio:notifyJukebox()
  local jukebox = TheApp.ui and TheApp.ui:getWindow(UIJukebox)
  if jukebox then
    jukebox:updatePlayButton()
  end
end

function Audio:reserveChannel()
  if self.sound_fx then
    return self.sound_fx:reserveChannel()
  else
    return -1
  end
end

function Audio:releaseChannel(channel)
  if self.sound_fx and channel > -1 then
    self.sound_fx:releaseChannel(channel)
  end
end

function Audio:destroy()
  self.has_bg_music = false
  self.not_loaded = not TheApp.config.audio
  self.speech_file_name = nil
  self.sound_fx = nil
  SDL.audio.destroy()
end

--! Restart the audio system. This may be because of a global audio change
--! or changing music sources.
function Audio:reinitAudioSystem()
  local jukebox_window = self.app.ui:getWindow(UIJukebox)
  if jukebox_window then
    jukebox_window:close()
  end
  self:stopBackgroundTrack()
  self:destroy()
  self:init()
  -- Restore speech data and sound libraries
  self.app:initLanguage()
  self:playRandomBackgroundTrack()
  if jukebox_window then
    self.app.ui:addWindow(UIJukebox(self.app))
  end
end

-- Load the playlist disabled tracks file
function Audio:readPlaylistPreferences()
  local path = cth_require("config_finder").config_filename:sub(1, -11) .. "disabledtracks.txt"
  local fi = io.open(path, "r")
  if not fi then return end -- Fail silently
  local disabled_tracks = {}
  for line in fi:lines() do
    disabled_tracks[line] = true
  end
  fi:close()
  return disabled_tracks
end

-- Create a set of playlist filenames that are disabled and write this to file
function Audio:updatePlaylistPreferences()
  local path = cth_require("config_finder").config_filename:sub(1, -11) .. "disabledtracks.txt"
  local fi, err = io.open(path, "w")
  if fi == nil or err then return end -- Fail silently
  for _, track in pairs(self.background_playlist) do
    if not track.enabled then fi:write(track.filename or track.filename_music, '\n') end
  end
  fi:close()
end

return Audio
