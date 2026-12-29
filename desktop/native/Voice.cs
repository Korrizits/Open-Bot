// Windows .NET Framework helper. Voice input is started only by a user gesture.
// Messages and voice names travel over pipes, never command-line arguments.
using System;
using System.IO;
using System.Linq;
using System.Text;
using System.Web.Script.Serialization;
using System.Speech.Synthesis;
using System.Speech.Recognition;
using System.Collections.Generic;
using System.Globalization;

internal static class Voice {
    static readonly JavaScriptSerializer Json = new JavaScriptSerializer();
    static void Event(string state, string text = "") {
        Console.WriteLine(Json.Serialize(new { state, text }));
        Console.Out.Flush();
    }
    static void Listen() {
        var installed = SpeechRecognitionEngine.InstalledRecognizers();
        var match = installed.FirstOrDefault(r => r.Culture.Equals(CultureInfo.CurrentUICulture)) ?? installed.FirstOrDefault();
        if (match == null) {
            Event("error","Install a Windows speech language or type your message.");
            return;
        }
        using (var engine = new SpeechRecognitionEngine(match)) {
            engine.LoadGrammar(new DictationGrammar());
            engine.SetInputToDefaultAudioDevice();
            engine.SpeechHypothesized += (s,e) => Event("partial", e.Result.Text);
            Event("listening");
            var result = engine.Recognize(TimeSpan.FromSeconds(45));
            if (result == null) Event("error","I didn’t hear speech. Try again or type a message.");
            else Event("result",result.Text);
        }
    }
    static int Main(string[] args) {
        Console.InputEncoding = new UTF8Encoding(false);
        Console.OutputEncoding = new UTF8Encoding(false);
        try {
            if (args.Length != 1) return 2;
            var action = args[0];
            if (action == "--listen") { Listen(); return 0; }
            using (var voice = new SpeechSynthesizer()) {
                var choices = voice.GetInstalledVoices().Where(v => v.Enabled).Select(v => v.VoiceInfo);
                if (action == "--voices") {
                    Console.Write(Json.Serialize(choices.Select(v => new {id=v.Id, name=v.Name, language=v.Culture.Name}).ToArray()));
                    return 0;
                }
                if (action != "--speak" && action != "--render") return 2;
                var data = Json.Deserialize<Dictionary<string,string>>(Console.In.ReadToEnd());
                string name;
                if(data.TryGetValue("voice",out name) && !String.IsNullOrWhiteSpace(name)) {
                    var selected = choices.FirstOrDefault(v => v.Id == name);
                    if (selected != null) voice.SelectVoice(selected.Name);
                }
                var text = data["text"];
                if(String.IsNullOrWhiteSpace(text) || text.Length > 8000) return 2;
                if(action == "--render") {
                    using (var buffer = new MemoryStream()) {
                        voice.SetOutputToWaveStream(buffer);
                        voice.Speak(text);
                        voice.SetOutputToNull();
                        if(buffer.Length>16777216) return 1;
                        buffer.Position = 0;
                        buffer.CopyTo(Console.OpenStandardOutput());
                    }
                } else {
                    voice.SetOutputToDefaultAudioDevice();
                    Event("speaking");
                    voice.Speak(text);
                    Event("finished");
                }
            }
            return 0;
        } catch {
            Event("error","Windows speech is unavailable. Check your device, language pack and microphone permissions.");
            return 1;
        }
    }
}
