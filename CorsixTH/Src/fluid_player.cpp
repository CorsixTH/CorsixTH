/*
Copyright (c) 2026 Stephen Baker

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
SOFTWARE.
*/

#include "fluid_player.h"

#include <cstdio>
#include <memory>
#include <stdexcept>

#include "lua_sdl.h"
#include "th_sound.h"
#include "xmi2mid.h"

namespace {
void wait_for_end_of_track(fluid_player_t* player,
                           std::atomic_flag& stopped_manually) {
  fluid_player_join(player);

  // join finishes on stop/pause/end of track, so we want to ensure we only
  // fire the music over callback when the track completes.
  if (!stopped_manually.test_and_set()) {
    SDL_Event e;
    SDL_zero(e);
    e.type = SDL_USEREVENT_MUSIC_OVER;
    SDL_PushEvent(&e);
  }
}
}  // namespace

fluid_player::fluid_player(const std::string& soundfont) {
  SDL_AudioSpec spec;
  spec.format = th::fluid::audio_format;
  spec.channels = th::fluid::audio_channels;
  spec.freq = th::fluid::audio_freq;

  audio_stream.reset(SDL_OpenAudioDeviceStream(
      SDL_AUDIO_DEVICE_DEFAULT_PLAYBACK, &spec, audio_stream_callback, this));

  settings.reset(new_fluid_settings());

  // match SDL audio settings
  fluid_settings_setint(settings.get(), "audio.period-size",
                        th::fluid::period_size);
  fluid_settings_setstr(settings.get(), "audio.sample-format", "float");
  fluid_settings_setint(settings.get(), "synth.audio-channels", 1);
  fluid_settings_setint(settings.get(), "synth.audio-groups", 1);
  fluid_settings_setnum(settings.get(), "synth.sample-rate",
                        th::fluid::audio_freq);

  // Let SDL3 manage the volume
  fluid_settings_setnum(settings.get(), "synth.gain", 1.0);

  // sound settings, matching defaults from fluidsynth 2.6
  // older defaults were not ideal.
  fluid_settings_setnum(settings.get(), "synth.chorus.depth", 4.25);
  fluid_settings_setnum(settings.get(), "synth.chorus.level", 0.6);
  fluid_settings_setint(settings.get(), "synth.chorus.nr", 3);
  fluid_settings_setnum(settings.get(), "synth.chorus.speed", 0.2);
  fluid_settings_setnum(settings.get(), "synth.reverb.damp", 0.3);
  fluid_settings_setnum(settings.get(), "synth.reverb.level", 0.7);
  fluid_settings_setnum(settings.get(), "synth.reverb.room-size", 0.5);
  fluid_settings_setnum(settings.get(), "synth.reverb.width", 0.8);

  // xmi / TH music settings
  fluid_settings_setstr(settings.get(), "synth.midi-bank-select", "gm");

  synth.reset(new_fluid_synth(settings.get()));
  soundfont_id = fluid_synth_sfload(synth.get(), soundfont.c_str(), true);
  if (soundfont_id == FLUID_FAILED) {
    std::fprintf(stderr, "Failed to load soundfont: %s\n", soundfont.c_str());
  }
}

fluid_player::~fluid_player() {
  stop();
  SDL_PauseAudioStreamDevice(audio_stream.get());
}

void fluid_player::set_volume(double volume) {
  float adj_vol =
      th::sound::linear_to_logarithmic_volume(static_cast<float>(volume));
  SDL_SetAudioStreamGain(audio_stream.get(), adj_vol);
}

void fluid_player::play_xmi(const unsigned char* xmi_data, size_t xmi_length) {
  if (player) {
    stop();
  }

  std::vector<uint8_t> midi_data = transcode_xmi_to_midi(xmi_data, xmi_length);
  if (midi_data.empty()) {
    throw std::runtime_error("Unable to transcode XMI data");
  }

  player.reset(new_fluid_player(synth.get()));
  fluid_player_add_mem(player.get(), midi_data.data(), midi_data.size());
  fluid_player_seek(player.get(), 0);
  fluid_player_play(player.get());
  SDL_ResumeAudioStreamDevice(audio_stream.get());
  stopped_manually.clear();
  wait_for_track_thread = std::thread(wait_for_end_of_track, player.get(),
                                      std::ref(stopped_manually));
}

void fluid_player::pause() {
  if (!player) {
    return;
  }
  stopped_manually.test_and_set();
  fluid_player_stop(player.get());
  if (wait_for_track_thread.joinable()) {
    wait_for_track_thread.join();
  }
}

void fluid_player::resume() {
  if (!player) {
    return;
  }
  // defensive, we expect the thread to have been joined by pause.
  if (wait_for_track_thread.joinable()) {
    wait_for_track_thread.join();
  }
  fluid_player_play(player.get());
  stopped_manually.clear();
  wait_for_track_thread = std::thread(wait_for_end_of_track, player.get(),
                                      std::ref(stopped_manually));
}

void fluid_player::stop() {
  if (!player) {
    return;
  }

  stopped_manually.test_and_set();
  fluid_player_stop(player.get());
  if (wait_for_track_thread.joinable()) {
    wait_for_track_thread.join();
  }
  fluid_synth_all_notes_off(synth.get(), -1);
  player.reset();
  SDL_PauseAudioStreamDevice(audio_stream.get());
}

void fluid_player::audio_stream_callback(void* userdata,
                                         SDL_AudioStream* stream,
                                         int additional_amount,
                                         int /*total_amount*/) {
  auto* plr = static_cast<fluid_player*>(userdata);

  while (additional_amount > 0) {
    int buffer_size =
        std::min(additional_amount,
                 static_cast<int>(plr->buffer.size() * sizeof(float)));
    fluid_synth_write_float(plr->synth.get(),
                            buffer_size / th::fluid::frame_size,
                            plr->buffer.data(), 0, 2, plr->buffer.data(), 1, 2);
    SDL_PutAudioStreamData(stream, plr->buffer.data(), buffer_size);
    additional_amount -= buffer_size;
  }
}
