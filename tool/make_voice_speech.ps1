Add-Type -AssemblyName System.Speech
# Windows only. Usage: powershell -File tool/make_voice_speech.ps1 <output-dir>
# Makes the recorded speech tool/voice_session.sh and tool/check_voice_offline.py replay:
# 9 commands behind "Coach", bare command words and three decoy sentences, in two
# voices at three speaking rates, as 16 kHz mono WAV.
$out = $args[0]
New-Item -ItemType Directory -Force $out | Out-Null
$phrases = @{
 'coach_repeat'='Coach, repeat'; 'coach_next'='Coach, next'; 'coach_back'='Coach, back'; 'coach_skip'='Coach, skip';
 'coach_pause'='Coach, pause'; 'coach_resume'='Coach, resume'; 'coach_stop'='Coach, stop';
 'coach_where_am_i'='Coach, where am I'; 'coach_how_am_i_doing'='Coach, how am I doing';
 'bare_next'='Next'; 'bare_stop'='Stop, pause, back, repeat, skip, resume.';
 'decoy1'='The coach told me to go back and repeat it next time.';
 'decoy2'='I will pause here, then skip to the next one and stop.';
 'decoy3'='Where am I going and how am I doing, said the coach.'
}
foreach ($v in 'Microsoft David Desktop','Microsoft Zira Desktop') {
  $s = New-Object System.Speech.Synthesis.SpeechSynthesizer
  $s.SelectVoice($v)
  $tag = ($v -split ' ')[1].ToLower()
  foreach ($rate in -1,0,2) {
    $s.Rate = $rate
    foreach ($k in $phrases.Keys) {
      $f = Join-Path $out ("{0}__{1}_r{2}.wav" -f $k,$tag,$rate)
      $fmt = New-Object System.Speech.AudioFormat.SpeechAudioFormatInfo(16000,[System.Speech.AudioFormat.AudioBitsPerSample]::Sixteen,[System.Speech.AudioFormat.AudioChannel]::Mono)
      $s.SetOutputToWaveFile($f,$fmt)
      $s.Speak($phrases[$k])
      $s.SetOutputToNull()
    }
  }
}
