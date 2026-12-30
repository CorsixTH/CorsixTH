/*
Copyright (c) 2009 Peter "Corsix" Cawley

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

#ifndef CORSIX_TH_TH_SOUND_H_
#define CORSIX_TH_TH_SOUND_H_
#include "config.h"

#include <SDL3/SDL.h>
#include <SDL3_mixer/SDL_mixer.h>

#include <array>
#include <cmath>
#include <memory>
#include <mutex>
#include <stdexcept>
#include <vector>

#include "vec2.h"

class SDL_AudioStream_deleter {
 public:
  void operator()(SDL_AudioStream* stream) const {
    SDL_DestroyAudioStream(stream);
  }
};
using SDL_AudioStream_unique_ptr =
    std::unique_ptr<SDL_AudioStream, SDL_AudioStream_deleter>;

class MIX_Audio_deleter {
 public:
  void operator()(MIX_Audio* audio) const { MIX_DestroyAudio(audio); }
};
using MIX_Audio_unique_ptr = std::unique_ptr<MIX_Audio, MIX_Audio_deleter>;

class MIX_Mixer_deleter {
 public:
  void operator()(MIX_Mixer* mixer) const { MIX_DestroyMixer(mixer); }
};
using MIX_Mixer_unique_ptr = std::unique_ptr<MIX_Mixer, MIX_Mixer_deleter>;

class MIX_Track_deleter {
 public:
  void operator()(MIX_Track* track) const { MIX_DestroyTrack(track); }
};
using MIX_Track_unique_ptr = std::unique_ptr<MIX_Track, MIX_Track_deleter>;

// Wrapper class for SDL_AudioLock that covers the C++ BasicLockable requirement
class sdl_audio_mutex {
 public:
  explicit sdl_audio_mutex(SDL_AudioStream* stream) noexcept
      : stream(stream) {};
  sdl_audio_mutex(const sdl_audio_mutex&) = delete;
  sdl_audio_mutex& operator=(const sdl_audio_mutex&) = delete;

  void lock() {
    if (!SDL_LockAudioStream(stream)) {
      throw std::runtime_error(SDL_GetError());
    }
  }

  void unlock() noexcept {
    // unlock is not allowed to fail in C++. As such there's nothing to do if
    // it does here except abort.
    if (!SDL_UnlockAudioStream(stream)) {
      std::abort();
    }
  }

 private:
  SDL_AudioStream* stream;
};

namespace th::sound {
class sdl_mixer {
 public:
  static constexpr int number_of_fx_channels = 32;

  sdl_mixer();
  MIX_Track* get_music_track() const;
  MIX_Track* get_fx_track(int channel) const;

  /**
   * Get the MIX_Mixer out of this wrapper class
   *
   * Be careful how you use the resulting mixer and what you create with it.
   * Do not create anything that has a lifetime tied to the mixer that may
   * live longer than this class.
   *
   * Do not store the MIX_Mixer.
   */
  MIX_Mixer* get_mixer() const;

 private:
  MIX_Mixer_unique_ptr mixer;
  //! Must be destroyed before the mixer.
  MIX_Track_unique_ptr music_track;
  std::array<MIX_Track_unique_ptr, number_of_fx_channels> fx_channels;
};

using mixer_ptr = std::unique_ptr<sdl_mixer>;

bool init();
void quit();
sdl_mixer* get_mixer();

/**
 * Convert linear volume from 0..1 to a logarithmic volume in the same
 * range.
 *
 * The function below is based on the formulas and approach explained in:
 * https://www.dr-lex.be/info-stuff/implement-a-volume-control.html
 *
 * Rather than use the fixed values in the table (which doesn't cover a low
 * enough range) I calculate a and b for a desired dynamic range. I use
 * a much lower dynamic range than even the lowest Dr. Lex accounts for,
 * because I assume no is is playing CorsixTH with 100% volume set anywhere
 * near their maximum speaker volume. This is part of the experience that
 * we can only guess in software. To get the true a and b values for the
 * formula we would need to measure the speaker volume of the user when the
 * game is at 100%, as well as the volume floor (background noise) in their
 * room.
 */
// Can be constexpr starting with C++26
inline float linear_to_logarithmic_volume(float volume) {
  // 0 is -Infinity in dB which the formula will not hit, so we compensate
  if (volume == 0) {
    return 0;
  }

  // Let r be the desired dynamic range.
  // a and b can be computed with the following:
  // constexpr double r = 40;
  // const double b = std::log(std::pow(10, r / 20));
  // const double a = 1 / std::pow(10, r / 20);

  constexpr float a = 0.01f;
  constexpr float b = 4.605170185988092f;

  return a * std::exp(b * volume);
}

}  // namespace th::sound

//! Utility class for accessing Theme Hospital's SOUND-0.DAT
class sound_archive {
 public:
  bool load_from_th_file(const uint8_t* pData, size_t iDataLength);

  //! Returns the number of sounds present in the archive
  size_t get_number_of_sounds() const;

  //! Gets the name of the sound at a given index
  const char* get_sound_name(size_t iIndex) const;

  //! Gets the duration (in milliseconds) of the sound at a given index
  size_t get_sound_duration(size_t iIndex);

  //! Opens the sound at a given index into an SDL_IOStream structure
  /*!
      The caller is responsible for closing/freeing the result.
  */
  SDL_IOStream* load_sound(size_t index);

 private:
  struct sound_dat_sound_info {
    std::array<char, 18> sound_name;
    uint32_t position;
    uint32_t length;
  };

  std::vector<uint8_t> data;
  std::vector<sound_dat_sound_info> sound_files;
};

class sound_player {
 public:
  enum class toggle_pause_result { error, paused, resumed };
  static constexpr uint32_t null_handle = 0u;
  static constexpr int number_of_channels = 32;

  sound_player();
  sound_player(const sound_player&) = delete;
  sound_player& operator=(const sound_player&) = delete;
  ~sound_player();

  static sound_player* get_singleton();

  void populate_from(sound_archive* pArchive);

  //! Plays the sound effect in the sound_archive with the given index.
  //!
  //! \param iIndex Index of the sound effect to play.
  //! \param dVolume Volume to play the sound effect at, in the range 0.0 to
  //!        1.0.
  //! \param loops The number of times to play the sound, -1 for 'practically'
  //!              infinite.
  //! \param pitch The frequency ratio to play the sound at: 1.0 as recorded,
  //!        more is higher and faster, less is lower and slower.
  //! \return The sound handle
  uint32_t play(size_t iIndex, double dVolume, int loops, double pitch = 1.0);

  //! Plays the sound effect in the sound_archive with the given index with
  //! volume attenuation based on the distance from the given position to the
  //! camera.
  //!
  //! \param iIndex Index of the sound effect to play.
  //! \param iX X coordinate of the sound effect.
  //! \param iY Y coordinate of the sound effect.
  //! \param loops The number of times to play the sound, -1 for 'practically'
  //!              infinite.
  //! \return The sound handle or 0 on error
  uint32_t play_at(size_t iIndex, vec2<int> pos, int loops);

  //! Plays the sound effect in the sound_archive with the given index with
  //! volume attenuation based on the distance from the given position to the
  //! camera.
  //!
  //! \param iIndex Index of the sound effect to play.
  //! \param dVolume Volume to play the sound effect at before attenuation, in
  //!        the range 0.0 to 1.0.
  //! \param iX X coordinate of the sound effect.
  //! \param iY Y coordinate of the sound effect.
  //! \param loops The number of times to play the sound, -1 for 'practically'
  //!              infinite.
  //! \param pitch The frequency ratio to play the sound at: 1.0 as recorded,
  //!        more is higher and faster, less is lower and slower.
  //! \return The sound handle or 0 on error
  uint32_t play_at(size_t iIndex, double dVolume, vec2<int> pos, int loops,
                   double pitch = 1.0);

  //! Pause playback on a given channel if playing, or resume if paused.
  //!
  //! \param handle The sound to toggle pause on.
  //! \return The result of the toggle: paused, resumed, or error.
  toggle_pause_result toggle_pause(uint32_t handle);

  //! Stops playback on a given channel.
  //!
  //! \param handle The sound to stop.
  void stop(uint32_t handle);

  //! Returns whether the sound matching the given handle is playing
  bool is_playing(uint32_t handle);

  //! Sets the default volume for sound effects.
  void set_sound_effect_volume(float volume);

  //! Enables or disables sound effects.
  //! Note: Only affects sounds played via play_at(int, int, int).
  void set_sound_effects_enabled(bool bOn);

  //! Sets the position of the camera for play_at calculations.
  void set_camera(vec2<int> pos, int iRadius);

  //! Reserves an SDL_mixer channel for exclusive use.
  //!
  //! Not necessary to use in conjunction with play() or play_at(), as these
  //! methods will automatically reserve and release channels.
  //!
  //! \return The reserved channel index, or -1 if no channels are available.
  int reserve_channel();

  //! Releases a previously reserved SDL_mixer channel.
  void release_channel(int channel);

 private:
  struct channel_data {
    int channel;
    uint32_t handle;
  };

  static sound_player* singleton;
  static void on_channel_finished(void* userdata, MIX_Track*);

  uint32_t play_raw(size_t iIndex, float volume, int loops, float pitch);

  //! Returns the channel that the handle is playing on or -1 if it is not
  //! playing.
  int playing_channel_for_handle(uint32_t handle);

  std::vector<MIX_Audio_unique_ptr> sounds;
  vec2<int> camera;
  float camera_radius;
  float sound_effect_volume;
  bool sound_effects_enabled;

  //! Each channel holds the handle of the track playing on it or null_handle
  //! if it is free.
  std::array<channel_data, number_of_channels> channels{};
  uint32_t next_playing_track_handle{0};

  /// Mutex to protect access to channels array and next_playing_track_handle.
  ///
  /// \remark Do not hold this mutex while calling any SDL_mixer (Mix_*)
  /// functions as SDL_mixer has its own internal lock which is held while
  /// calling on_channel_finished and could lead to deadlocks.
  std::recursive_mutex channel_mutex{};
};

#endif  // CORSIX_TH_TH_SOUND_H_
