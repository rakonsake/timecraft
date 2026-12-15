using Microsoft.UI.Xaml;
using TimeCraft.Core;
using TimeCraft.Windows.UI;

namespace TimeCraft.Windows;

/// <summary>
/// Run by CI with --smoke-test result.txt and TIMECRAFT_SUPPORT_DIR pointing at an empty folder:
/// adds sample data, starts and stops timers, opens every section, then writes PASS or the error and exits.
/// </summary>
internal static class SmokeTest
{
    public static void Run(MainWindow window, string resultPath)
    {
        var log = new List<string>();
        var app = AppState.Current;
        var sections = new List<string> { "projects", "entries", "reports", "focus", "diary", "settings", "projects" };
        Guid teamProject = Guid.Empty;
        var step = 0;
        var timer = window.DispatcherQueue.CreateTimer();
        timer.Interval = TimeSpan.FromMilliseconds(700);
        void Finish(bool ok, string message)
        {
            timer.Stop();
            log.Add(ok ? "PASS" : "FAIL " + message);
            File.WriteAllLines(resultPath, log);
            Program.ExitCode = ok ? 0 : 1;
            window.QuitForTest();
        }
        try
        {
            var tr = app.Tracker;
            if (Environment.GetEnvironmentVariable("TIMECRAFT_SUPPORT_DIR") is not { Length: > 0 })
                throw new InvalidOperationException("Set TIMECRAFT_SUPPORT_DIR to a throwaway folder for the smoke test.");
            var client = new Client { Name = "ลูกค้า Smoke" };
            var project = new Project { ClientId = client.Id, Name = "Smoke project", DefaultHourlyRate = 500, PlannedHours = 10 };
            var task = new TaskItem { ProjectId = project.Id, Name = "งานทดสอบ", Tags = ["smoke"] };
            tr.Upsert(client);
            tr.Upsert(project);
            tr.Upsert(task);
            tr.Upsert(new TimeEntry { TaskId = task.Id, Start = Clock.NowWholeSeconds().AddHours(-26), End = Clock.NowWholeSeconds().AddHours(-25), Note = "yesterday", Diary = "ok", Rating = 4 });
            tr.Settings.DiaryPrompt = DiaryPromptMode.Never;
            app.Timers.Start(task.Id);
            log.Add("timer started: " + (tr.RunningEntries.Count == 1));
            app.Timers.Start(task.Id, withFocus: true);
            log.Add("focus active: " + app.Focus.IsActive);

            // A team in a throwaway folder: create it, move a project into it, open its dashboard.
            var shared = Path.Combine(app.Store.Folder, "team-cloud");
            Directory.CreateDirectory(shared);
            var space = app.Teams.Create("ทีม Smoke", "Smoke Owner", shared, Environment.MachineName);
            var tp = new Project { Name = "Team smoke project" };
            var tt = new TaskItem { ProjectId = tp.Id, Name = "Team task" };
            tr.Upsert(tp);
            tr.Upsert(tt);
            tr.Upsert(new TimeEntry { TaskId = tt.Id, Start = Clock.NowWholeSeconds().AddHours(-3), End = Clock.NowWholeSeconds().AddHours(-2), Note = "team hour" });
            app.SaveNow();
            space.Share(tp.Id);
            app.SyncTeams(announce: true);
            teamProject = tp.Id;
            if (space.Team?.Entries.Count != 1) throw new InvalidOperationException("team entry not in the team folder");
            log.Add("team created and project shared");
            sections.Insert(sections.Count - 1, "team:" + GuidText.Lower(space.Id));
        }
        catch (Exception e) { Finish(false, e.ToString()); return; }
        timer.Tick += (_, _) =>
        {
            try
            {
                if (step < sections.Count)
                {
                    window.Navigate(sections[step]);
                    log.Add("opened " + sections[step]);
                    step++;
                    return;
                }
                app.Timers.StopAll();
                app.SaveNow();
                var reloaded = new DataStore(app.Store.Folder);
                reloaded.Load();
                if (File.ReadAllText(reloaded.FilePath).Contains(GuidText.Upper(teamProject), StringComparison.OrdinalIgnoreCase))
                    throw new InvalidOperationException("a team project was written to data.json");
                if (reloaded.LoadFailed || reloaded.Data.Entries.Count != 3 || reloaded.Data.FocusIntervals.Count != 1)
                    throw new InvalidOperationException($"saved data: failed={reloaded.LoadFailed} entries={reloaded.Data.Entries.Count} focus={reloaded.Data.FocusIntervals.Count}");
                log.Add("saved and reloaded data.json");
                Finish(true, "");
            }
            catch (Exception e) { Finish(false, e.ToString()); }
        };
        timer.Start();
        Application.Current.UnhandledException += (_, e) => Finish(false, e.Exception.ToString());
    }
}
