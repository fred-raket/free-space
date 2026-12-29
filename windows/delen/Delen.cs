// Free Space - catalogus van schijven, kaarten en projecten
// Copyright (C) 2026 Fred Raket
// Vrije software onder de GNU GPL v3.0 of later, zie LICENSE.
// Delen in Verkenner: neemt de gekozen bestanden aan en geeft de paden door aan FreeSpace.exe --stuur.
using System;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Text;
using System.Threading;
using Windows.Foundation;
using System.Collections.Generic;
using Windows.ApplicationModel;
using Windows.ApplicationModel.Activation;
using Windows.ApplicationModel.DataTransfer;

static class Delen {
    static string here = AppDomain.CurrentDomain.BaseDirectory;
    static void Log(string t) { try { if (File.Exists(here + "delen.log")) File.AppendAllText(here + "delen.log", t + "\r\n", Encoding.UTF8); } catch (Exception) { } }

    [MTAThread] static int Main(string[] args) {
        try {
            Log("--- start, args: " + string.Join(" | ", args));
            Log("pakket: " + Package.Current.Id.FullName);
            var e = AppInstance.GetActivatedEventArgs();
            Log("soort: " + (e == null ? "geen" : e.Kind.ToString()));
            var s = e as ShareTargetActivatedEventArgs;
            if (s == null) return 1;
            var op = s.ShareOperation;
            if (!op.Data.Contains(StandardDataFormats.StorageItems)) { op.ReportError("Free Space kan alleen bestanden en mappen sturen."); return 1; }
            op.ReportStarted();
            var ask = op.Data.GetStorageItemsAsync();
            while (ask.Status == AsyncStatus.Started) Thread.Sleep(20);
            var items = ask.GetResults();
            op.ReportDataRetrieved();
            var paths = items.Select(i => i.Path).Where(p => !string.IsNullOrEmpty(p)).ToList();
            foreach (var i in items) Log("item: " + i.Name + " > " + i.Path);
            if (paths.Count > 0 && File.Exists(here + "FreeSpace.exe"))
                Process.Start(new ProcessStartInfo(here + "FreeSpace.exe", "--stuur " + string.Join(" ", paths.Select(p => "\"" + p + (p.EndsWith("\\") ? "\\" : "") + "\""))) { UseShellExecute = false });
            op.ReportCompleted();
            Log("klaar: " + paths.Count);
            return 0;
        } catch (Exception x) { Log("fout: " + x); return 2; }
    }
}
