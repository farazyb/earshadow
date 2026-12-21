# Builds assets/packs/gettysburg from the public-domain text of the Gettysburg Address (1863).
# Clips are spoken by the Windows speech synthesizer; word start times come from its
# word-boundary events (approximate), and a word ends where the next begins (the last at clip end).
param([string]$Out = "$PSScriptRoot\..\assets\packs\gettysburg")
Add-Type -AssemblyName System.Speech
Add-Type -TypeDefinition @"
using System; using System.Collections.Generic; using System.Speech.Synthesis;
public static class Shadow {
  public static List<object[]> Render(string text, string wav) {
    var words = new List<object[]>();
    using (var s = new SpeechSynthesizer()) {
      s.SelectVoiceByHints(VoiceGender.NotSet, VoiceAge.NotSet, 0, new System.Globalization.CultureInfo("en-US"));
      s.Rate = -2;
      s.SetOutputToWaveFile(wav, new System.Speech.AudioFormat.SpeechAudioFormatInfo(22050, System.Speech.AudioFormat.AudioBitsPerSample.Sixteen, System.Speech.AudioFormat.AudioChannel.Mono));
      s.SpeakProgress += (o, e) => words.Add(new object[]{ e.Text, (int)e.AudioPosition.TotalMilliseconds });
      s.Speak(text);
    }
    return words;
  }
}
"@ -ReferencedAssemblies System.Speech
$sentences = @(
 "Four score and seven years ago our fathers brought forth on this continent a new nation.",
 "It is altogether fitting and proper that we should do this.",
 "The world will little note nor long remember what we say here.",
 "It is for us the living to be dedicated to the unfinished work.",
 "We here highly resolve that these dead shall not have died in vain.",
 "This nation shall have a new birth of freedom.",
 "Government of the people, by the people, for the people, shall not perish from the earth."
)
New-Item -ItemType Directory -Force "$Out\clips" | Out-Null
$list = @(); $i = 0
foreach ($t in $sentences) {
  $i++; $name = "clips/{0:D3}.wav" -f $i; $path = Join-Path $Out $name
  $w = [Shadow]::Render($t, $path)
  $dur = [int]((Get-Item $path).Length - 44) / (22050*2) * 1000
  $dur = [int]$dur
  # The synthesizer's positions drift past the clip's end on long sentences, so
  # when the last word would not fit, every start is scaled down to fit.
  $last = $w[$w.Count - 1]
  $lastEnd = $last[1] + [Math]::Max(120, 75 * $last[0].Length)
  $scale = if ($lastEnd -gt $dur - 100) { ($dur - 100) / $lastEnd } else { 1.0 }
  $words = @()
  for ($k = 0; $k -lt $w.Count; $k++) {
    $start = [int]($w[$k][1] * $scale)
    $end = if ($k + 1 -lt $w.Count) { [int]($w[$k+1][1] * $scale) } else { $dur }
    $words += [ordered]@{ text = $w[$k][0]; startMs = $start; endMs = $end }
  }
  $list += [ordered]@{ id = "s{0:D3}" -f $i; text = $t; audio = $name; durationMs = $dur; words = $words }
}
$m = [ordered]@{
  format = "screenless-shadowing-pack/1"; id = "gettysburg-sample"; title = "Gettysburg Address, sample"
  language = "en"; license = "Public domain: text by Abraham Lincoln, 1863; audio synthesized for this project"
  sentences = $list
}
$json = $m | ConvertTo-Json -Depth 6
[IO.File]::WriteAllText((Join-Path $Out "manifest.json"), $json, (New-Object Text.UTF8Encoding $false))
