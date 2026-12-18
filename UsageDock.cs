
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using System.Windows.Forms;

static class Program {
    internal static readonly string Home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
    internal static readonly string Root = AppDomain.CurrentDomain.BaseDirectory;
    internal static readonly string ClaudeData = Path.Combine(Root, "claude-usage.json");
    [STAThread]
    static void Main(string[] args) {
        if (args.Contains("--probe")) { try { File.WriteAllText(Path.Combine(Root,"probe.json"), new JavaScriptSerializer().Serialize(Usage.Codex())); } catch { Environment.ExitCode = 1; } return; }
        if (args.Contains("--probe-claude")) {
            try {
                var reading = Usage.FetchClaude();
                File.WriteAllText(Path.Combine(Root,"claude-probe.txt"), "OK");
            } catch (System.Net.WebException error) {
                using (var response = error.Response as System.Net.HttpWebResponse)
                    File.WriteAllText(Path.Combine(Root,"claude-probe.txt"), response == null ? error.Status.ToString() : ((int)response.StatusCode).ToString());
            } catch (Exception error) {
                File.WriteAllText(Path.Combine(Root,"claude-probe.txt"),error.GetType().Name);
            }
            return;
        }
        bool first;
        using (var mutex = new Mutex(true, @"Local\UsageDock-Widget", out first))
        using (var wake = new EventWaitHandle(false, EventResetMode.AutoReset, @"Local\UsageDock-Show")) {
            if (!first) { wake.Set(); return; }
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            using (var window = new Dock(wake)) Application.Run(window);
        }
    }
}
class Meter {
    public double Left { get; set; }
    public long Reset { get; set; }
    internal string Remaining { get { return Left.ToString("0.#") + "%"; } }
    internal string Countdown {
        get {
            if (Reset <= 0) return "";
            var time = DateTimeOffset.FromUnixTimeSeconds(Reset) - DateTimeOffset.UtcNow;
            if (time.TotalSeconds <= 0) return "갱신 대기";
            if (time.TotalDays >= 1) return string.Format("{0}일 {1}시간 후 초기화", time.Days, time.Hours);
            if (time.TotalHours >= 1) return string.Format("{0}시간 {1}분 후 초기화", time.Hours, time.Minutes);
            return string.Format("{0}분 후 초기화", Math.Max(1, time.Minutes));
        }
    }
}
class Snapshot {
    public Meter Short { get; set; }
    public Meter Week { get; set; }
    public Meter Fable { get; set; }
    public string Plan { get; set; }
    public DateTime Updated { get; set; }
    internal bool HasData { get { return Short != null || Week != null; } }
}
static class Usage {
    internal static string CodexExe {
        get {
            var npm = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData),
                @"npm\node_modules\@openai\codex\node_modules\@openai\codex-win32-x64\vendor\x86_64-pc-windows-msvc\bin\codex.exe");
            if (File.Exists(npm)) return npm;
            var local = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), @"Programs\OpenAI\Codex\bin\codex.exe");
            if (File.Exists(local)) return local;
            return "codex.exe";
        }
    }
    internal static string ClaudeExe {
        get {
            var local = Path.Combine(Program.Home, @".local\bin\claude.exe");
            return File.Exists(local) ? local : "claude.exe";
        }
    }
    static Dictionary<string,object> Obj(object x) { return x as Dictionary<string,object>; }
    static object Get(Dictionary<string,object> x, string key) {
        object value;
        return x != null && x.TryGetValue(key, out value) ? value : null;
    }
    static Meter Parse(Dictionary<string,object> x, string used, string reset) {
        if (Get(x, used) == null) return null;
        return new Meter { Left = Math.Max(0, Math.Min(100, 100 - Convert.ToDouble(Get(x, used)))), Reset = Convert.ToInt64(Get(x, reset)) };
    }
    internal static Snapshot Codex() {
        var json = new JavaScriptSerializer();
        using (var proc = Process.Start(new ProcessStartInfo(CodexExe, "app-server") {
            UseShellExecute = false, CreateNoWindow = true, RedirectStandardInput = true, RedirectStandardOutput = true,
            RedirectStandardError = true, StandardOutputEncoding = Encoding.UTF8, WorkingDirectory = Program.Root
        })) {
            proc.BeginErrorReadLine();
            try {
                proc.StandardInput.WriteLine("{\"id\":1,\"method\":\"initialize\",\"params\":{\"clientInfo\":{\"name\":\"usage_dock\",\"version\":\"1.0\"}}}");
                proc.StandardInput.WriteLine("{\"method\":\"initialized\"}");
                proc.StandardInput.WriteLine("{\"id\":2,\"method\":\"account/rateLimits/read\"}");
                var deadline = DateTime.UtcNow.AddSeconds(20);
                while (DateTime.UtcNow < deadline) {
                    var read = proc.StandardOutput.ReadLineAsync();
                    if (!read.Wait(Math.Max(1, (int)(deadline - DateTime.UtcNow).TotalMilliseconds)) || read.Result == null) break;
                    Dictionary<string,object> reply;
                    try { reply = Obj(json.DeserializeObject(read.Result)); } catch (ArgumentException) { continue; }
                    if (Convert.ToString(Get(reply, "id")) != "2") continue;
                    var result = Obj(Get(reply, "result"));
                    var limits = Obj(Get(Obj(Get(result, "rateLimitsByLimitId")), "codex")) ?? Obj(Get(result, "rateLimits"));
                    var snapshot = new Snapshot { Updated = DateTime.Now, Plan = Convert.ToString(Get(limits,"planType")) };
                    foreach (var key in new[] { "primary", "secondary" }) {
                        var entry = Obj(Get(limits,key));
                        var meter = Parse(entry,"usedPercent","resetsAt");
                        int minutes = Convert.ToInt32(Get(entry, "windowDurationMins"));
                        if (minutes == 300) snapshot.Short = meter;
                        if (minutes == 10080) snapshot.Week = meter;
                    }
                    if (snapshot.HasData) return snapshot;
                    throw new InvalidOperationException("Codex 한도를 받을 수 없습니다.");
                }
                throw new TimeoutException("Codex 조회 응답 대기 시간 초과");
            } finally {
                proc.StandardInput.Close();
                if (!proc.WaitForExit(700)) proc.Kill();
            }
        }
    }
    internal static bool? SignedIn(bool isCodex) {
        try {
            using (var proc = Process.Start(new ProcessStartInfo(
                isCodex ? CodexExe : ClaudeExe, isCodex ? "login status" : "auth status --json") {
                UseShellExecute = false, CreateNoWindow = true, RedirectStandardOutput = true,
                RedirectStandardError = true, WorkingDirectory = Program.Root
            })) {
                var output = proc.StandardOutput.ReadToEndAsync();
                var error = proc.StandardError.ReadToEndAsync();
                if (!proc.WaitForExit(7000)) { proc.Kill(); return null; }
                if (!isCodex) {
                    var status = Obj(new JavaScriptSerializer().DeserializeObject(output.Result));
                    return Get(status,"loggedIn") as bool?;
                }
                if (proc.ExitCode == 0) return true;
                var message = output.Result + error.Result;
                return message.IndexOf("not logged in", StringComparison.OrdinalIgnoreCase) >= 0 ? (bool?)false : null;
            }
        } catch (Exception) { return null; }
    }
    internal static Snapshot FetchClaude() {
        var config = Environment.GetEnvironmentVariable("CLAUDE_CONFIG_DIR");
        if (string.IsNullOrWhiteSpace(config)) config = Path.Combine(Program.Home, ".claude");
        var json = new JavaScriptSerializer();
        var credentials = Obj(json.DeserializeObject(File.ReadAllText(Path.Combine(config, ".credentials.json"))));
        var token = Convert.ToString(Get(Obj(Get(credentials,"claudeAiOauth")),"accessToken"));
        if (string.IsNullOrWhiteSpace(token)) throw new InvalidOperationException("Claude CLI sign-in required");
        System.Net.ServicePointManager.SecurityProtocol = System.Net.SecurityProtocolType.Tls12;
        var request = (System.Net.HttpWebRequest)System.Net.WebRequest.Create("https://api.anthropic.com/api/oauth/usage");
        request.AllowAutoRedirect = false;
        request.Timeout = 9000;
        request.ReadWriteTimeout = 9000;
        request.Accept = "application/json";
        request.Headers["Authorization"] = "Bearer " + token;
        request.Headers["anthropic-beta"] = "oauth-2025-04-20";
        using (var response = (System.Net.HttpWebResponse)request.GetResponse())
        using (var reader = new StreamReader(response.GetResponseStream())) {
            if (response.StatusCode != System.Net.HttpStatusCode.OK) throw new InvalidOperationException("Claude usage unavailable");
            var data = Obj(json.DeserializeObject(reader.ReadToEnd()));
            var result = new Snapshot { Updated = DateTime.Now,
                Short = ParseClaudeLive(Obj(Get(data,"five_hour"))),
                Week = ParseClaudeLive(Obj(Get(data,"seven_day"))),
                Fable = ParseClaudeFable(Get(data,"limits") as System.Collections.IEnumerable) };
            if (!result.HasData) throw new InvalidOperationException("Claude returned no usage windows");
            return result;
        }
    }
    // Fable 주간 한도는 limits 배열에 scope_key가 "fable"인 항목으로 들어온다.
    static Meter ParseClaudeFable(System.Collections.IEnumerable limits) {
        if (limits == null) return null;
        foreach (var item in limits) {
            var limit = Obj(item);
            var model = Obj(Get(Obj(Get(limit,"scope")),"model"));
            bool fable = string.Equals(Convert.ToString(Get(limit,"scope_key")),"fable",StringComparison.OrdinalIgnoreCase)
                || string.Equals(Convert.ToString(Get(model,"display_name")),"Fable",StringComparison.OrdinalIgnoreCase);
            if (!fable) continue;
            var used = Get(limit,"percent_precise") ?? Get(limit,"percent");
            if (used == null) return null;
            DateTimeOffset reset;
            var hasReset = DateTimeOffset.TryParse(Convert.ToString(Get(limit,"resets_at")), out reset);
            return new Meter { Left = Math.Max(0, Math.Min(100, 100 - Convert.ToDouble(used))),
                Reset = hasReset ? reset.ToUnixTimeSeconds() : 0 };
        }
        return null;
    }
    static Meter ParseClaudeLive(Dictionary<string,object> window) {
        var used = Get(window,"utilization");
        if (used == null) return null;
        DateTimeOffset reset;
        var hasReset = DateTimeOffset.TryParse(Convert.ToString(Get(window,"resets_at")), out reset);
        return new Meter { Left = Math.Max(0, Math.Min(100, 100 - Convert.ToDouble(used))),
            Reset = hasReset ? reset.ToUnixTimeSeconds() : 0 };
    }
    internal static Snapshot Claude() {
        if (!File.Exists(Program.ClaudeData)) return null;
        try {
            var data = Obj(new JavaScriptSerializer().DeserializeObject(File.ReadAllText(Program.ClaudeData)));
            return new Snapshot {
                Updated = DateTimeOffset.FromUnixTimeSeconds(Convert.ToInt64(Get(data,"updated"))).LocalDateTime,
                Short = Parse(Obj(Get(data,"five_hour")),"used_percentage","resets_at"),
                Week = Parse(Obj(Get(data,"seven_day")),"used_percentage","resets_at")
            };
        } catch (IOException) { return null; } catch (ArgumentException) { return null; }
    }
}
sealed class ResetPing {
    readonly string file;
    readonly Action dispatch;
    long scheduled, handled;
    DateTime retryAfter;

    internal ResetPing(string stateFile, Action send) {
        file = stateFile;
        dispatch = send;
        if (File.Exists(file)) {
            string[] fields = File.ReadAllText(file).Split(' ');
            if (fields.Length == 2) {
                long.TryParse(fields[0], out scheduled);
                long.TryParse(fields[1], out handled);
            }
        }
    }

    void Save(long next, long last) {
        string temp = file + ".tmp";
        File.WriteAllText(temp, next + " " + last);
        if (File.Exists(file)) File.Replace(temp, file, null);
        else File.Move(temp, file);
        scheduled = next;
        handled = last;
    }

    internal void Tick(bool? signedIn, Meter meter, long now) {
        if (!signedIn.HasValue || DateTime.UtcNow < retryAfter) return;
        try {
            if (!signedIn.Value) {
                if (scheduled != 0) Save(0, handled);
                return;
            }
            if (scheduled > 0 && now >= scheduled) {
                long due = scheduled, previous = handled;
                Save(0, due);
                try { dispatch(); }
                catch { Save(due, previous); throw; }
            }
            if (meter != null && meter.Reset > now && meter.Reset > handled && meter.Reset != scheduled)
                Save(meter.Reset, handled);
        } catch (Exception ex) {
            retryAfter = DateTime.UtcNow.AddMinutes(1);
            Log(file, ex.GetType().Name);
        }
    }

    static void Log(string path, string message) {
        try { File.AppendAllText(path + ".log", DateTime.UtcNow.ToString("o") + " " + message + Environment.NewLine); }
        catch (IOException) {} catch (UnauthorizedAccessException) {}
    }

    internal static ResetPing For(bool openai) {
        string path = Path.Combine(Program.Root, openai ? "codex-reset.state" : "claude-reset.state");
        return new ResetPing(path, () => {
            const string message = "연결 확인입니다. 확인이라고만 답해 주세요.";
            var info = new ProcessStartInfo(openai ? Usage.CodexExe : Usage.ClaudeExe,
                openai ? "exec --ephemeral --ignore-rules --ignore-user-config --skip-git-repo-check --sandbox read-only -"
                       : "-p --no-session-persistence --strict-mcp-config --tools \"\"") {
                WorkingDirectory = Program.Root, CreateNoWindow = true, UseShellExecute = false,
                RedirectStandardOutput = true, RedirectStandardError = true, RedirectStandardInput = true
            };
            var child = Process.Start(info);
            Task.Run(() => {
                using (child) {
                    try {
                        child.BeginOutputReadLine();
                        child.BeginErrorReadLine();
                        byte[] input = Encoding.UTF8.GetBytes(message);
                        child.StandardInput.BaseStream.Write(input, 0, input.Length);
                        child.StandardInput.Close();
                        if (!child.WaitForExit(120000)) { child.Kill(); Log(path, "timeout"); }
                        else Log(path, "exit " + child.ExitCode);
                    } catch (Exception ex) { Log(path, ex.GetType().Name); }
                }
            });
        });
    }
}
sealed class Dock : Form {
    readonly ResetPing codexPing, claudePing;
    class Choice {
        public bool Enabled { get; set; }
        public Choice() { Enabled = true; }
    }
    readonly string prefsFile = Path.Combine(Program.Root,"provider-settings.json");
    Dictionary<string,Choice> prefs = new Dictionary<string,Choice>();
    void SavePrefs() {
        var tmp = prefsFile + ".tmp";
        File.WriteAllText(tmp,new JavaScriptSerializer().Serialize(prefs));
        if (File.Exists(prefsFile)) File.Replace(tmp,prefsFile,null); else File.Move(tmp,prefsFile);
    }
    ContextMenuStrip ServiceMenu() {
        var menu = new ContextMenuStrip();
        foreach (var name in new[]{"Codex","Claude","Fable"}) {
            var item = new ToolStripMenuItem(name == "Fable" ? "Claude Fable 사용량" : name);
            menu.Opening += (s,e) => { item.Checked = prefs[name].Enabled; item.Enabled = name != "Fable" || C; };
            item.Click += (s,e) => {
                prefs[name].Enabled = !prefs[name].Enabled;
                SavePrefs();
                nextRefresh = DateTime.Now;
                LayoutChoices();
            };
            menu.Items.Add(item);
        }
        return menu;
    }
    bool C { get { return prefs["Claude"].Enabled; } }
    bool O { get { return prefs["Codex"].Enabled; } }
    bool F { get { return C && prefs["Fable"].Enabled; } }
    void LayoutChoices() {
        int count=(C?1:0)+(O?1:0);
        ClientSize=new Size(320,Math.Max(62,34+88*count));
        codexLogin.Top=C?123:35;
        hover.ClientSize=new Size(F?271:221,Math.Max(54,43+24*count));
        foreach(Control label in hover.Controls) {
            if(label.Tag == null) continue;
            bool second=(int)label.Tag==2;
            label.Visible=second?O:C;
            label.Top=second && C?61:37;
        }
        fableHead.Visible=F; fableValue.Visible=F;
        Place(); UpdateLoginButtons(); UpdateTray(); Invalidate();
    }
    readonly Color ink = Color.FromArgb(30, 43, 48), muted = Color.FromArgb(87, 108, 114);
    readonly Color teal = Color.FromArgb(24, 123, 107), clay = Color.FromArgb(186, 84, 59);
    readonly Font heading = new Font("Segoe UI", 12, FontStyle.Bold);
    readonly Font body = new Font("Malgun Gothic", 9);
    readonly Font small = new Font("Malgun Gothic", 8);
    readonly NotifyIcon tray;
    readonly ToolTip tips = new ToolTip();
    readonly EventWaitHandle wake;
    readonly System.Windows.Forms.Timer timer = new System.Windows.Forms.Timer { Interval = 1000 };
    readonly Button pin;
    readonly string autoFile = Path.Combine(Program.Root,"auto-message.txt");
    bool autoMessage;
    void AddAutoSwitch() {
        autoMessage = !File.Exists(autoFile) || File.ReadAllText(autoFile).Trim() != "off";
        var toggle = new CheckBox { Appearance=Appearance.Button, AutoCheck=true, Checked=autoMessage,
            Bounds=new Rectangle(160,6,29,20), FlatStyle=FlatStyle.Flat, TabStop=true };
        toggle.FlatAppearance.BorderSize=0;
        Action describe=()=> {
            toggle.AccessibleName="5시간 초기화 자동 메시지 " + (autoMessage?"켜짐":"꺼짐");
            tips.SetToolTip(toggle,toggle.AccessibleName);
        };
        toggle.Paint+=(s,e)=>{
            var g=e.Graphics;
            g.Clear(BackColor);
            g.SmoothingMode=System.Drawing.Drawing2D.SmoothingMode.AntiAlias;
            using(var track=new SolidBrush(toggle.Checked ? Color.FromArgb(39,135,101) : Color.FromArgb(115,127,124))) {
                g.FillEllipse(track,1,3,14,14); g.FillRectangle(track,8,3,12,14); g.FillEllipse(track,13,3,14,14);
            }
            g.FillEllipse(Brushes.White,toggle.Checked?15:3,5,10,10);
            if(toggle.Focused) ControlPaint.DrawFocusRectangle(g,toggle.ClientRectangle);
        };
        toggle.CheckedChanged+=(s,e)=>{
            autoMessage=toggle.Checked;
            File.WriteAllText(autoFile,autoMessage?"on":"off");
            if (!autoMessage) {
                long now=DateTimeOffset.UtcNow.ToUnixTimeSeconds();
                codexPing.Tick(false,null,now); claudePing.Tick(false,null,now);
            }
            describe(); toggle.Invalidate();
        };
        describe(); Controls.Add(toggle);
    }
    readonly Button claudeLogin, codexLogin;
    readonly ToolStripItem claudeLoginMenu, codexLoginMenu;
    bool? claudeSignedIn, codexSignedIn;
    bool hotkeyRegistered, claudeFailed;
    const int RefreshHotkeyId = 8714;
    [System.Runtime.InteropServices.DllImport("user32.dll")]
    static extern bool RegisterHotKey(IntPtr window, int id, uint modifiers, uint key);
    [System.Runtime.InteropServices.DllImport("user32.dll")]
    static extern bool UnregisterHotKey(IntPtr window, int id);

    protected override void OnHandleCreated(EventArgs e) {
        base.OnHandleCreated(e);
        hotkeyRegistered = RegisterHotKey(Handle, RefreshHotkeyId, 0x4007, 0x51);
    }
    protected override void OnHandleDestroyed(EventArgs e) {
        if (hotkeyRegistered) UnregisterHotKey(Handle, RefreshHotkeyId);
        hotkeyRegistered = false;
        base.OnHandleDestroyed(e);
    }
    protected override void WndProc(ref Message message) {
        if (message.Msg == 0x0312 && message.WParam.ToInt32() == RefreshHotkeyId) RefreshCodex();
        else base.WndProc(ref message);
    }
    readonly Button stripButton;
    readonly Button moveButton;
    readonly string spotFile = Path.Combine(Program.Root,"window-position.txt");
    Point? savedSpot;
    bool moveMode;
    [System.Runtime.InteropServices.DllImport("user32.dll")]
    static extern bool ReleaseCapture();
    [System.Runtime.InteropServices.DllImport("user32.dll")]
    static extern IntPtr SendMessage(IntPtr window, int message, IntPtr wParam, IntPtr lParam);
    void LoadSpot() {
        try {
            if (!File.Exists(spotFile)) return;
            var fields = File.ReadAllText(spotFile).Trim().Split(' ');
            int x, y;
            if (fields.Length == 2 && int.TryParse(fields[0], out x) && int.TryParse(fields[1], out y)) savedSpot = new Point(x, y);
        } catch (IOException) {} catch (UnauthorizedAccessException) {}
    }
    void SaveSpot() {
        savedSpot = Location;
        try { File.WriteAllText(spotFile, Location.X + " " + Location.Y); }
        catch (IOException) {} catch (UnauthorizedAccessException) {}
    }
    void ResetSpot() {
        savedSpot = null;
        try { File.Delete(spotFile); } catch (IOException) {} catch (UnauthorizedAccessException) {}
        Place();
    }
    void ToggleMove() {
        moveMode = !moveMode;
        moveButton.ForeColor = moveMode ? teal : ink;
        string tip = moveMode ? "창 이동 중 · 드래그해서 옮긴 뒤 누르면 위치 고정" : "창 위치 고정됨 · 누르면 마우스로 이동";
        moveButton.AccessibleName = tip;
        tips.SetToolTip(moveButton, tip);
        Cursor = moveMode ? Cursors.SizeAll : Cursors.Default;
        if (!moveMode) SaveSpot();
    }
    protected override void OnMouseDown(MouseEventArgs e) {
        base.OnMouseDown(e);
        if (!moveMode || e.Button != MouseButtons.Left) return;
        ReleaseCapture();
        SendMessage(Handle, 0xA1, (IntPtr)2, IntPtr.Zero);
    }
    protected override void OnResizeEnd(EventArgs e) {
        base.OnResizeEnd(e);
        if (moveMode) SaveSpot();
    }
    void DisplayChanged(object sender, EventArgs e) {
        if (!exiting && IsHandleCreated) BeginInvoke(new Action(Place));
    }
    readonly Form strip;
    readonly Form hover;
    readonly Label[] hoverValues = new Label[4];
    readonly Label fableHead, fableValue;
    Point hoverAnchor;
    DateTime hoverDue = DateTime.MaxValue;
    readonly Label stripText;
    readonly ToolStripMenuItem stripMenu;
    readonly string stripPreference = Path.Combine(Program.Root,"tray-strip.txt");
    bool showStrip;
    Snapshot codex, claude;
    bool exiting, refreshing, codexFailed;
    DateTime nextRefresh;
    internal Dock(EventWaitHandle wake) {
        this.wake = wake;
        if (File.Exists(prefsFile)) {
            try { prefs=new JavaScriptSerializer().Deserialize<Dictionary<string,Choice>>(File.ReadAllText(prefsFile)) ?? prefs; }
            catch (ArgumentException) {}
        }
        foreach (var name in new[]{"Claude","Codex","Fable"})
            if (!prefs.ContainsKey(name) || prefs[name]==null) prefs[name]=new Choice();
        codexPing=ResetPing.For(true);
        claudePing=ResetPing.For(false);
        Text = "Usage Dock";
        FormBorderStyle = FormBorderStyle.None;
        StartPosition = FormStartPosition.Manual;
        ShowInTaskbar = false;
        TopMost = true;
        AutoScaleMode = AutoScaleMode.None;
        ClientSize = new Size(320, 210);
        BackColor = Color.FromArgb(235, 242, 240);
        DoubleBuffered = true;
        ButtonAt("↻", 192, 6, 22, 20, "새로고침", (s,e) => RefreshCodex());
        AddAutoSwitch();
        moveButton = ButtonAt("✥", 264, 6, 22, 20, "창 위치 고정됨 · 누르면 마우스로 이동", (s,e) => ToggleMove());
        moveButton.Cursor = Cursors.Default;
        LoadSpot();
        Microsoft.Win32.SystemEvents.DisplaySettingsChanged += DisplayChanged;
        pin = ButtonAt("◆", 216, 6, 22, 20, "항상 위 켜짐", (s,e) => TogglePin());
        ButtonAt("×", 288, 6, 22, 20, "트레이로 숨기기", (s,e) => Hide());
        showStrip = !File.Exists(stripPreference) || File.ReadAllText(stripPreference) != "off";
        stripButton = ButtonAt("▬", 240, 6, 22, 20, "작업표시줄 위 요약 전환", (s,e) => ToggleStrip());
        claudeLogin = ButtonAt("로그인", 244, 35, 57, 19, "Claude 브라우저 로그인", (s,e) => Login(false));
        codexLogin = ButtonAt("로그인", 244, 123, 57, 19, "Codex 브라우저 로그인", (s,e) => Login(true));
        strip = new TrayStrip();
        strip.FormBorderStyle = FormBorderStyle.None;
        strip.StartPosition = FormStartPosition.Manual;
        strip.ShowInTaskbar = false;
        strip.TopMost = true;
        strip.ClientSize = new Size(320,24);
        stripText = new Label { Dock = DockStyle.Fill, TextAlign = ContentAlignment.MiddleCenter,
            BackColor = ink, ForeColor = Color.White, Font = small,
            Text = "Claude · 조회 대기    |    Codex · 조회 대기" };
        stripText.MouseClick += (s,e) => { if(e.Button==MouseButtons.Left) ToggleVisible(); };
        strip.Controls.Add(stripText);
        var menu = ServiceMenu();
        var services = ServiceMenu();
        ContextMenuStrip = menu;
        menu.Items.Add(new ToolStripSeparator());
        menu.Items.Add("새로고침", null, (s,e) => RefreshCodex());
        menu.Items.Add("항상 위 전환", null, (s,e) => TogglePin());
        stripMenu = new ToolStripMenuItem("작업표시줄 위 요약", null, (s,e) => ToggleStrip());
        menu.Items.Add(stripMenu);
        menu.Items.Add("창 위치 초기화", null, (s,e) => ResetSpot());
        stripText.ContextMenuStrip = services;
        codexLoginMenu = menu.Items.Add("Codex 로그인", null, (s,e) => Login(true));
        claudeLoginMenu = menu.Items.Add("Claude 로그인", null, (s,e) => Login(false));
        UpdateLoginButtons();
        menu.Items.Add("종료", null, (s,e) => { exiting = true; Close(); });
        hover = new TrayStrip {
            FormBorderStyle = FormBorderStyle.None, ShowInTaskbar = false, TopMost = true,
            StartPosition = FormStartPosition.Manual, ClientSize = new Size(221,91),
            BackColor = Color.White
        };
        hover.ContextMenuStrip=services;
        hover.Paint += (s,e) => {
            using (var border = new Pen(Color.FromArgb(196,211,206)))
                e.Graphics.DrawRectangle(border, 0, 0, hover.Width-1, hover.Height-1);
            using (var rule = new Pen(Color.FromArgb(220,231,228)))
                e.Graphics.DrawLine(rule, 12, 31, hover.Width-12, 31);
        };
        HoverLabel("남은 한도", 12, 7, 83, muted, ContentAlignment.MiddleLeft);
        HoverLabel("5시간", 97, 7, 47, muted, ContentAlignment.MiddleRight);
        HoverLabel("주간", 156, 7, 53, muted, ContentAlignment.MiddleRight);
        HoverLabel("Claude", 12, 37, 83, clay, ContentAlignment.MiddleLeft);
        HoverLabel("Codex", 12, 61, 83, teal, ContentAlignment.MiddleLeft);
        for (int i = 0; i < hoverValues.Length; i++)
            hoverValues[i] = HoverLabel("—", i % 2 == 0 ? 97 : 156, i < 2 ? 37 : 61,
                i % 2 == 0 ? 47 : 53, ink, ContentAlignment.MiddleRight);
        fableHead = HoverLabel("Fable", 213, 7, 46, muted, ContentAlignment.MiddleRight);
        fableValue = HoverLabel("—", 213, 37, 46, ink, ContentAlignment.MiddleRight);
        tray = new NotifyIcon { Icon = MakeIcon(), Visible = true, ContextMenuStrip = services };
        tray.MouseMove += (s,e) => {
            if (hover.Visible || hoverDue != DateTime.MaxValue) return;
            hoverAnchor = Cursor.Position;
            hoverDue = DateTime.Now.AddMilliseconds(250);
        };
        tray.MouseDown += (s,e) => HideHover();
        var hoverTimer = new System.Windows.Forms.Timer { Interval = 80 };
        hoverTimer.Tick += (s,e) => TrackHover();
        hover.Disposed += (s,e) => hoverTimer.Dispose();
        hoverTimer.Start();
        tray.MouseClick += (s,e) => { if (e.Button == MouseButtons.Left) ToggleVisible(); };
        timer.Tick += (s,e) => {
            if (wake.WaitOne(0)) ShowDock();
            if (claudeSignedIn == true) {
                var cached = Usage.Claude();
                if (cached != null && (claude == null || cached.Updated > claude.Updated)) {
                    // 상태줄 캐시에는 Fable 한도가 없으므로 마지막 실시간 조회 값을 이어받는다.
                    if (claude != null) cached.Fable = claude.Fable;
                    claude = cached;
                    claudeFailed = true;
                }
            }
            long now = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
            codexPing.Tick(autoMessage && O ? codexSignedIn : false, codex == null ? null : codex.Short, now);
            claudePing.Tick(autoMessage && C ? claudeSignedIn : false, claude == null ? null : claude.Short, now);
            if (DateTime.Now >= nextRefresh) RefreshCodex();
            UpdateTray();
            if (Visible) Invalidate();
        };
        Shown += (s,e) => { LayoutChoices(); ApplyStrip(); timer.Start(); };
    }
    Label HoverLabel(string title, int x, int y, int width, Color color, ContentAlignment align) {
        var label = new Label { Text = title, Bounds = new Rectangle(x,y,width,21), ForeColor = color,
            TextAlign = align, Font = width < 55 ? body : small };
        if (y>=37) label.Tag=y==37?1:2;
        hover.Controls.Add(label);
        return label;
    }
    void HideHover() {
        hoverDue = DateTime.MaxValue;
        hover.Hide();
    }
    void TrackHover() {
        if (hoverDue == DateTime.MaxValue) return;
        var point = Cursor.Position;
        if (ContextMenuStrip.Visible || hover.ContextMenuStrip.Visible) return;
        if (hover.Visible && Rectangle.Union(hover.Bounds,new Rectangle(hoverAnchor.X-15,hoverAnchor.Y-15,30,30)).Contains(point)) return;
        if (Math.Abs(point.X-hoverAnchor.X) > 15 || Math.Abs(point.Y-hoverAnchor.Y) > 15) {
            HideHover();
            return;
        }
        if (hover.Visible || DateTime.Now < hoverDue) return;
        var area = Screen.FromPoint(point).WorkingArea;
        hover.Location = new Point(
            Math.Max(area.Left, Math.Min(point.X - hover.Width / 2, area.Right - hover.Width)),
            Math.Max(area.Top, Math.Min(point.Y - 24, area.Bottom - 3) - hover.Height));
        UpdateTray();
        hover.Show();
    }
    Icon MakeIcon() {
        using (var bitmap = new Bitmap(32,32))
        using (var g = Graphics.FromImage(bitmap)) {
            g.Clear(ink);
            using (var b = new SolidBrush(teal)) g.FillRectangle(b,6,7,8,19);
            using (var b = new SolidBrush(Color.Salmon)) g.FillRectangle(b,18,13,8,13);
            IntPtr handle = bitmap.GetHicon();
            using (var icon = Icon.FromHandle(handle)) {
                var copy = (Icon)icon.Clone();
                DestroyIcon(handle);
                return copy;
            }
        }
    }
    [System.Runtime.InteropServices.DllImport("user32.dll")]
    static extern bool DestroyIcon(IntPtr handle);
    Button ButtonAt(string title, int x, int y, int w, int h, string tooltip, EventHandler action) {
        var button = new Button { Text = title, Bounds = new Rectangle(x,y,w,h), Font = small, ForeColor = ink,
            FlatStyle = FlatStyle.Flat, BackColor = Color.FromArgb(224, 235, 232), TabStop = true, AccessibleName = tooltip };
        button.FlatAppearance.BorderSize = 0;
        button.Click += action;
        tips.SetToolTip(button, tooltip);
        Controls.Add(button);
        return button;
    }
    void Place() {
        var area = Screen.PrimaryScreen.WorkingArea;
        strip.Location = new Point(area.Right - strip.Width - 12, area.Bottom - strip.Height - 3);
        var spot = new Point(area.Right - Width - 12, area.Bottom - Height - (showStrip ? strip.Height + 9 : 9));
        if (savedSpot.HasValue) {
            // 저장된 위치의 모니터가 지금도 연결돼 있을 때만 복원하고, 없으면 초기 위치를 쓴다.
            var center = new Point(savedSpot.Value.X + Width / 2, savedSpot.Value.Y + Height / 2);
            foreach (var screen in Screen.AllScreens) {
                if (!screen.Bounds.Contains(center)) continue;
                var work = screen.WorkingArea;
                spot = new Point(Math.Max(work.Left, Math.Min(savedSpot.Value.X, work.Right - Width)),
                    Math.Max(work.Top, Math.Min(savedSpot.Value.Y, work.Bottom - Height)));
                break;
            }
        }
        Location = spot;
    }
    void ToggleStrip() {
        showStrip = !showStrip;
        File.WriteAllText(stripPreference, showStrip ? "on" : "off");
        ApplyStrip();
    }
    void ApplyStrip() {
        stripMenu.Checked = showStrip;
        stripButton.ForeColor = showStrip ? teal : muted;
        Place();
        if (showStrip) strip.Show(); else strip.Hide();
    }
    sealed class TrayStrip : Form {
        protected override bool ShowWithoutActivation { get { return true; } }
        protected override CreateParams CreateParams {
            get { var p = base.CreateParams; p.ExStyle |= 0x08000080; return p; }
        }
    }
    void ShowDock() { Place(); Show(); Activate(); }
    void ToggleVisible() { if (Visible) Hide(); else ShowDock(); }
    void TogglePin() {
        TopMost = !TopMost;
        pin.Text = TopMost ? "◆" : "◇";
        tips.SetToolTip(pin, TopMost ? "항상 위 켜짐" : "항상 위 꺼짐");
    }
    void Login(bool openai) {
        try {
            var login = Process.Start(new ProcessStartInfo(openai ? Usage.CodexExe : Usage.ClaudeExe, openai ? "login" : "auth login") {
                UseShellExecute = true, WorkingDirectory = Program.Home
            });
            nextRefresh = DateTime.Now.AddSeconds(12);
            if (login != null) {
                login.Exited += (s,e) => {
                    login.Dispose();
                    if (!exiting && IsHandleCreated) BeginInvoke(new Action(() => { nextRefresh = DateTime.Now; }));
                };
                login.EnableRaisingEvents = true;
            }
        } catch (Exception) {
            MessageBox.Show(this, "로그인 명령을 열 수 없습니다. 해당 CLI 설치를 확인해 주세요.", Text, MessageBoxButtons.OK, MessageBoxIcon.Information);
        }
    }
    void UpdateLoginButtons() {
        claudeLogin.Visible = C && claudeSignedIn != true;
        codexLogin.Visible = O && codexSignedIn != true;
        claudeLoginMenu.Available = C && claudeSignedIn != true;
        codexLoginMenu.Available = O && codexSignedIn != true;
    }
    async void RefreshCodex() {
        if (refreshing || exiting) return;
        refreshing = true;
        nextRefresh = DateTime.Now.AddMinutes(3);
        Invalidate();
        try {
            var claudeCheck = C ? Task.Run(() => Usage.SignedIn(false)) : Task.FromResult<bool?>(false);
            var codexCheck = O ? Task.Run(() => Usage.SignedIn(true)) : Task.FromResult<bool?>(false);
            claudeSignedIn = await claudeCheck ?? claudeSignedIn;
            if (claudeSignedIn == false) { claude = null; claudeFailed = false; }
            if (claudeSignedIn == true && claude == null) { claude = Usage.Claude(); claudeFailed = true; }
            var liveClaude = claudeSignedIn == true ? Task.Run((Func<Snapshot>)Usage.FetchClaude) : null;
            codexSignedIn = await codexCheck ?? codexSignedIn;
            if (codexSignedIn == false) codex = null;
            if (!exiting) UpdateLoginButtons();
            codexFailed = false;
            if (codexSignedIn != false) {
                try {
                    codex = await Task.Run((Func<Snapshot>)Usage.Codex);
                    codexSignedIn = true;
                } catch (Exception) { codexFailed = true; }
            }
            if (liveClaude != null) {
                try { claude = await liveClaude; claudeFailed = false; }
                catch (Exception) { claudeFailed = true; }
            }
        } finally { refreshing = false; }
        if (!exiting) { UpdateLoginButtons(); UpdateTray(); Invalidate(); }
    }
    string Summary(Snapshot value) {
        if (value == null) return "대기 중";
        return "5h " + (value.Short == null ? "—" : value.Short.Remaining) + " · 주간 " + (value.Week == null ? "—" : value.Week.Remaining)
            + (value == claude && F ? " · Fable " + (value.Fable == null ? "—" : value.Fable.Remaining) : "");
    }
    void UpdateTray() {
        stripText.Text = string.Join("   |   ",new[]{C?"Claude "+Summary(claude):null,O?"Codex "+Summary(codex):null}.Where(x=>x!=null));
        if(!C && !O) stripText.Text="우클릭하여 서비스 추가";
        // 요약 막대는 글자가 잘리지 않도록 폭만 늘리고, 높이는 그대로 둔다.
        int stripWidth=Math.Max(320,TextRenderer.MeasureText(stripText.Text,small).Width+28);
        if(strip.ClientSize.Width!=stripWidth) { strip.ClientSize=new Size(stripWidth,24); Place(); }
        fableValue.Text = claude == null || claude.Fable == null ? "—" : claude.Fable.Remaining;
        var meters = new[] { claude == null ? null : claude.Short, claude == null ? null : claude.Week,
            codex == null ? null : codex.Short, codex == null ? null : codex.Week };
        for (int i = 0; i < meters.Length; i++)
            hoverValues[i].Text = meters[i] == null ? "—" : meters[i].Remaining;
    }
    protected override void OnFormClosing(FormClosingEventArgs e) {
        if (!exiting && e.CloseReason == CloseReason.UserClosing) { e.Cancel = true; Hide(); }
        else { exiting = true; timer.Stop(); tray.Visible = false; }
        base.OnFormClosing(e);
    }
    protected override void Dispose(bool disposing) {
        if (disposing) { Microsoft.Win32.SystemEvents.DisplaySettingsChanged -= DisplayChanged; if (tray != null) { var icon = tray.Icon; tray.Dispose(); icon.Dispose(); } if (hover != null) hover.Dispose(); if (strip != null) strip.Dispose(); timer.Dispose(); tips.Dispose(); heading.Dispose(); body.Dispose(); small.Dispose(); }
        base.Dispose(disposing);
    }
    protected override void OnPaint(PaintEventArgs e) {
        base.OnPaint(e);
        using (var b = new Pen(Color.FromArgb(196,211,206))) e.Graphics.DrawRectangle(b,0,0,Width-1,Height-1);
        if (!C && !O) Label(e.Graphics,"우클릭하여 서비스 추가",body,ink,14,29,280);
        if (O) Card(e.Graphics, C ? 117 : 29, "Codex", codex, teal, codexSignedIn == false ? "로그인 필요" : refreshing ? "조회 중" : "사용량 조회 대기", codexFailed, false);
        if (C) Card(e.Graphics, 29, "Claude", claude, clay, claudeSignedIn == false ? "로그인 필요" : claudeFailed ? "최신 사용량 조회 실패" : "사용량 조회 대기", claudeFailed, F);
    }
    void Card(Graphics g, int y, string name, Snapshot data, Color accent, string waiting, bool failed, bool fable) {
        using (var b = new SolidBrush(Color.White)) g.FillRectangle(b, 8, y, 304, 82);
        using (var b = new SolidBrush(accent)) g.FillRectangle(b, 8, y+6, 3, 18);
        var plan = data == null || string.IsNullOrWhiteSpace(data.Plan) ? "" : " · " + data.Plan;
        Label(g, name + plan, heading, ink, 18, y+1, fable ? 96 : 218);
        DrawMeter(g, y+23, "5시간", data == null ? null : data.Short, accent);
        DrawMeter(g, y+42, "주간", data == null ? null : data.Week, accent);
        string status = data == null ? waiting : "갱신 " + data.Updated.ToString("M/d HH:mm") + (failed ? " · 최근 저장값" : "");
        if (!fable) { Label(g, status, small, muted, 18, y+59, 280); return; }
        // 카드 높이를 늘리지 않도록 갱신 시각은 제목 줄 오른쪽으로 올리고, 아래 줄에 Fable 한도를 그린다.
        DrawMeter(g, y+61, "Fable", data == null ? null : data.Fable, accent);
        int right = claudeLogin.Visible ? claudeLogin.Left - 6 : 302;
        TextRenderer.DrawText(g, status, small, new Rectangle(116, y+6, right-116, 18), muted,
            TextFormatFlags.NoPadding | TextFormatFlags.SingleLine | TextFormatFlags.EndEllipsis | TextFormatFlags.Right);
    }
    void DrawMeter(Graphics g, int y, string label, Meter meter, Color accent) {
        Label(g, label, small, ink,18,y,50);
        using (var b = new SolidBrush(Color.FromArgb(230,238,237))) g.FillRectangle(b,67,y+6,67,5);
        if (meter != null) using (var b = new SolidBrush(accent)) g.FillRectangle(b,67,y+6,(int)Math.Round(67*meter.Left/100),5);
        Label(g, meter == null ? "—" : meter.Remaining, body, ink,142,y-1,55);
        if (meter != null) Label(g, meter.Countdown, small, muted,195,y,109);
    }
    void Label(Graphics g, string text, Font font, Color color, int x, int y, int width) {
        TextRenderer.DrawText(g,text,font,new Rectangle(x,y,width,25),color,TextFormatFlags.NoPadding | TextFormatFlags.SingleLine | TextFormatFlags.EndEllipsis);
    }
}









