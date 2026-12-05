--[[ Copyright (c) 2026 Artem Argus "ARGAMX" Gusakov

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

--[[
The background music follows the game pause, but only when the game is what
paused it. The jukebox, the movie player and the game pause all share one pause
flag, so these tests are as much about who does *not* get overridden as about
who does.

The real pauseBackgroundTrack is used throughout, with SDL as the only thing
faked. Stubbing the toggle itself would test the stub rather than the rule that
the game pause must not resume music somebody else owns.
]]

describe("Audio:", function()
  local AudioClass
  local audio
  local sdl_calls

  --! Build an Audio sharing nothing but the class, in the style of
  --! world_spec.lua, so that the constructor's SDL work is not needed.
  --! Anything truthy stands in for a playing track.
  local function make_audio(opts)
    opts = opts or {}
    audio = {
      background_paused = opts.paused,
      app = {config = {music_volume = 0.5}},
    }
    -- Set outright rather than with `opts.no_music and nil or {}`, which
    -- always yields the `or` branch and so never means "no music" at all.
    if not opts.no_music then
      audio.background_music = {}
    end
    setmetatable(audio, {__index = AudioClass})
    return audio
  end

  --! How many times the music was paused or resumed at the SDL boundary.
  local function toggles()
    local n = 0
    for _, call in ipairs(sdl_calls) do
      if call == "pause" or call == "resume" then n = n + 1 end
    end
    return n
  end

  --! Stand in for the jukebox or the movie player, which toggle the music
  -- without going near the game pause.
  local function toggle_from_elsewhere()
    audio:pauseBackgroundTrack()
  end

  before_each(function()
    require("corsixth")
    require("class_test_base")
    require("TH")

    -- audio.lua pulls these in at load time and neither exists in the test
    -- environment. Only pausing and resuming music are faked; nothing else
    -- here reaches the audio system.
    sdl_calls = {}
    local function record(name)
      return function()
        sdl_calls[#sdl_calls + 1] = name
        return true
      end
    end
    package.loaded["sdl"] = {audio = {
      pauseMusic = record("pause"),
      resumeMusic = record("resume"),
      playMusic = record("play"),
      setMusicVolume = function(volume)
        sdl_calls[#sdl_calls + 1] = "volume " .. tostring(volume)
      end,
    }}
    package.loaded["rnc"] = {}

    require("audio")
    AudioClass = _G["Audio"]
  end)

  it("does nothing when there is no music", function()
    make_audio({no_music = true})
    audio:onStartPause()
    audio:onEndPause()
    assert.are_same({}, sdl_calls)
  end)

  it("pauses the music with the game and claims it", function()
    make_audio()
    audio:onStartPause()
    assert.is_true(audio.background_paused)
    assert.is_true(audio.background_paused_by_game_pause)
    assert.equal(1, toggles())
  end)

  it("resumes the music with the game", function()
    make_audio()
    audio:onStartPause()
    audio:onEndPause()
    assert.is_nil(audio.background_paused)
    assert.is_nil(audio.background_paused_by_game_pause)
    assert.equal(2, toggles())
  end)

  it("does not resume the music when the game did not pause it", function()
    make_audio()
    audio:onEndPause()
    assert.are_same({}, sdl_calls)
  end)

  it("leaves music the player already paused alone", function()
    -- The player paused it from the jukebox, then paused the game. Pausing the
    -- game must not resume what they stopped, and unpausing must not start it.
    make_audio({paused = true})
    audio:onStartPause()
    assert.is_true(audio.background_paused)
    assert.is_nil(audio.background_paused_by_game_pause)
    assert.equal(0, toggles())

    audio:onEndPause()
    assert.equal(0, toggles())
    assert.is_true(audio.background_paused)
  end)

  it("leaves music the player resumed during the pause alone", function()
    -- The jukebox is reachable while paused, so the player can press play.
    make_audio()
    audio:onStartPause()
    toggle_from_elsewhere()
    assert.is_nil(audio.background_paused)

    -- Unpausing must not toggle again, which would pause it.
    audio:onEndPause()
    assert.equal(2, toggles())
    assert.is_nil(audio.background_paused)
  end)

  it("leaves music the player paused again during the pause alone", function()
    -- Paused by the game, then the player stops it and starts it again from
    -- the jukebox, leaving it paused. That is their choice, not ours.
    make_audio()
    audio:onStartPause()
    toggle_from_elsewhere()
    toggle_from_elsewhere()
    assert.is_true(audio.background_paused)

    audio:onEndPause()
    assert.equal(3, toggles())
    assert.is_true(audio.background_paused)
  end)

  it("does not resume music that has since stopped", function()
    make_audio()
    audio:onStartPause()
    audio.background_music = nil

    audio:onEndPause()
    assert.equal(1, toggles())
  end)

  it("leaves the music muted while it is paused", function()
    -- The real toggle mutes as well as pausing, because SDL can report music
    -- as paused while it is still playing. Both must be undone on resume.
    make_audio()
    audio:onStartPause()
    assert.are_same({"pause", "volume 0"}, sdl_calls)

    sdl_calls = {}
    audio:onEndPause()
    assert.are_same({"resume", "volume 0.5"}, sdl_calls)
  end)

  it("lets a track chosen during a pause disconnect from the game pause", function()
    -- The game pauses the music and claims it.
    make_audio()
    audio:onStartPause()
    assert.is_true(audio.background_paused_by_game_pause)
    assert.is_true(audio.background_paused)

    -- The player picks the next track from the jukebox while still paused.
    audio.app.config.play_music = true
    audio.background_playlist = {{music = "track_data"}}
    audio:playBackgroundTrack(1)

    -- The new track started, and the game no longer owns it.
    local played = false
    for _, call in ipairs(sdl_calls) do
      if call == "play" then played = true end
    end
    assert.is_true(played)
    assert.is_nil(audio.background_paused_by_game_pause)
    assert.is_nil(audio.background_paused)

    -- Unpausing must not resume a track the player chose.
    audio:onEndPause()
    assert.is_nil(audio.background_paused_by_game_pause)
    assert.is_nil(audio.background_paused)
    assert.has_no(sdl_calls, "resume")
  end)

  it("lets an XMI track chosen during a pause disconnect from the game pause", function()
    -- The game pauses the music and claims it.
    make_audio()
    audio:onStartPause()
    assert.is_true(audio.background_paused_by_game_pause)
    assert.is_true(audio.background_paused)

    -- XMI track played through the (fluid) midi player while still paused.
    audio.app.config.play_music = true
    audio.background_playlist = {{is_xmi = true}}
    audio.getFileData = function() return "xmi_data" end
    audio.midi_player = {
      setVolume = function() return true end,
      playXmi = function() return true end,
    }
    audio:playBackgroundTrack(1)

    -- The new track started, and the game no longer owns it.
    assert.is_nil(audio.background_paused_by_game_pause)
    assert.is_nil(audio.background_paused)

    -- Unpausing must not resume a track the player chose.
    audio:onEndPause()
    assert.is_nil(audio.background_paused_by_game_pause)
    assert.is_nil(audio.background_paused)
  end)
end)
