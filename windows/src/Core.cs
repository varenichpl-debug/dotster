using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Web.Script.Serialization;

namespace Dotster {
    public sealed class TaskRecord {
        public string id { get; set; }
        public string title { get; set; }
        public string status { get; set; }
        public int? progress { get; set; }
        public string detail { get; set; }
        public string tool { get; set; }
        public string project { get; set; }
        public string resume { get; set; }
        public int? etaSeconds { get; set; }
        public string scheduledAt { get; set; }
        public string scheduleTitle { get; set; }
        public string created { get; set; }
        public string updated { get; set; }
    }
    public sealed class ProjectRecord {
        public string id { get; set; }
        public string title { get; set; }
        public string detail { get; set; }
        public string updated { get; set; }
    }
    public sealed class State {
        public int schema { get; set; }
        public string lastTaskWrite { get; set; }
        public Dictionary<string, TaskRecord> tasks { get; set; }
        public Dictionary<string, ProjectRecord> projects { get; set; }
        public State() { schema=1; tasks=new Dictionary<string,TaskRecord>(StringComparer.Ordinal); projects=new Dictionary<string,ProjectRecord>(StringComparer.Ordinal); }
    }

    public sealed class Store {
        public const int MaxBytes=20000000;
        private readonly string directory, stateFile, lockFile;
        public string DirectoryPath { get { return directory; } }
        public string StatePath { get { return stateFile; } }
        public static string DefaultDirectory {
            get {
                string p=Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
                if (String.IsNullOrEmpty(p)) throw new IOException("Не найдена личная папка LocalAppData.");
                return Path.Combine(p,"Dotster");
            }
        }
        public Store(string location) {
            directory=Path.GetFullPath(location); stateFile=Path.Combine(directory,"state.json"); lockFile=Path.Combine(directory,"state.lock");
            Directory.CreateDirectory(directory);
            RejectLink(directory); RejectLink(stateFile); RejectLink(lockFile);
            using (Acquire()) {
                if(File.Exists(stateFile)) ReadUnlocked();
                else WriteUnlocked(new State());
            }
        }
        private static void RejectLink(string path) {
            if((File.Exists(path) || Directory.Exists(path)) && (File.GetAttributes(path)&FileAttributes.ReparsePoint)!=0)
                throw new IOException("Путь к локальной базе не должен быть ссылкой.");
        }
        // Exclusive sharing, automatically released even after a crash. Never spin in background.
        private FileStream Acquire(int maxWait=3000) {
            RejectLink(directory); RejectLink(lockFile);
            DateTime deadline=DateTime.UtcNow.AddMilliseconds(maxWait);
            do {
                try { return new FileStream(lockFile,FileMode.OpenOrCreate,FileAccess.ReadWrite,FileShare.None); }
                catch(IOException) { if(DateTime.UtcNow>=deadline) break; Thread.Sleep(35); }
            } while(true);
            throw new IOException("Локальная база занята. Попробуйте один раз позже.");
        }
        public static JavaScriptSerializer Serializer() {
            JavaScriptSerializer j = new JavaScriptSerializer(); j.MaxJsonLength=MaxBytes; j.RecursionLimit=48; return j;
        }
        public State Read(int maxWait=3000) { using(Acquire(maxWait)) { return ReadUnlocked(); } }
        private State ReadUnlocked() {
            RejectLink(stateFile);
            FileInfo f=new FileInfo(stateFile);
            if(!f.Exists || f.Length>MaxBytes) throw new IOException("Некорректный размер базы.");
            State s;
            using(FileStream r=new FileStream(stateFile,FileMode.Open,FileAccess.Read,FileShare.Read))
            using(StreamReader reader=new StreamReader(r,new UTF8Encoding(false,true),true))
                s=Serializer().Deserialize<State>(reader.ReadToEnd());
            if(s==null || s.schema!=1 || s.tasks==null || s.projects==null)
                throw new IOException("Неподдерживаемая или повреждённая локальная база. Она не сброшена.");
            foreach(KeyValuePair<string,TaskRecord> kv in s.tasks) {
                TaskRecord t=kv.Value;
                if(t==null || kv.Key!=t.id || !Commands.ValidID(t.id) || !Commands.Statuses.Contains(t.status) || String.IsNullOrEmpty(t.title) ||
                    (t.progress.HasValue && (t.progress.Value<0 || t.progress.Value>100)))
                    throw new IOException("Повреждённая карточка. База не изменена.");
            }
            foreach(KeyValuePair<string,ProjectRecord> kv in s.projects)
                if(kv.Value==null || kv.Key!=kv.Value.id || !Commands.ValidID(kv.Value.id) || String.IsNullOrEmpty(kv.Value.title))
                    throw new IOException("Повреждён проект. База не изменена.");
            return s;
        }
        private void WriteUnlocked(State state) {
            RejectLink(stateFile);
            string tmp=Path.Combine(directory,"state-"+Guid.NewGuid().ToString("N")+".tmp");
            byte[] data=new UTF8Encoding(false).GetBytes(Serializer().Serialize(state));
            if(data.Length>MaxBytes) throw new IOException("Превышен допустимый размер базы.");
            try {
                using(FileStream f = new FileStream(tmp,FileMode.CreateNew,FileAccess.Write,FileShare.None)) {
                    f.Write(data,0,data.Length); f.Flush(true);
                }
                // Same-volume atomic replace. No delete-and-rewrite fallback; preserve existing file on failure.
                if(File.Exists(stateFile)) File.Replace(tmp,stateFile,null);
                else File.Move(tmp,stateFile);
                if(!File.ReadAllBytes(stateFile).SequenceEqual(data)) throw new IOException("Запись не подтверждена; повторите ту же команду.");
                ReadUnlocked();
            } finally { if(File.Exists(tmp)) File.Delete(tmp); }
        }
        public void Update(Action<State> fn) {
            using(Acquire()) { State s=ReadUnlocked(); fn(s); WriteUnlocked(s); }
        }
    }

    public static class Commands {
        public const string Version="1.1.1-beta.1";
        public static bool TryScheduledDate(string input,out DateTimeOffset value) {
            value=default(DateTimeOffset);
            return input!=null && Regex.IsMatch(input,@"\A[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(?:\.[0-9]{1,7})?(?:Z|[+-][0-9]{2}:[0-9]{2})\z",RegexOptions.CultureInvariant)
                && DateTimeOffset.TryParse(input,CultureInfo.InvariantCulture,DateTimeStyles.None,out value);
        }
        public static int Group(TaskRecord t) {
            switch(t.status) {
                case "running":return 6; case "review":return 2;
                case "deferred":return 1; case "blocked":case "failed":return 3;
                case "waiting":return 4; case "queued":return 0;
                default:return 5;
            }
        }
        public static IEnumerable<TaskRecord> ScheduledOn(State s,DateTime day) {
            return s.tasks.Values.Where(t=>!Done(t)).Select(t=>{DateTimeOffset d;return new { task=t,date=TryScheduledDate(t.scheduledAt,out d)?(DateTimeOffset?)d:null };})
                .Where(x=>x.date.HasValue&&x.date.Value.LocalDateTime.Date==day.Date)
                .OrderBy(x=>x.date.Value).ThenBy(x=>x.task.id,StringComparer.Ordinal).Select(x=>x.task);
        }

        public static readonly HashSet<string> Statuses=new HashSet<string>(
            new string[]{"running","queued","review","waiting","blocked","deferred","failed","complete","cancelled","unknown"},StringComparer.Ordinal);
        public const string Help="Dotster — локальный CLI\n"
            +"  --cli show\n  --cli bootstrap\n  --cli task ID \"Название\" STATUS [--progress 0..100|unknown] [--detail \"Комментарий\"] [--tool \"Программа\"] [--eta-seconds N] [--resume-prompt \"Продолжение\"] [--project ID] [--scheduled-at ISO8601|unknown] [--schedule-title \"Подпись\"]\n"
            +"  --cli project ID \"Название\" [--detail \"Описание\"]\n  --cli self-test\n"
            +"Статусы: running, queued, review, waiting, blocked, deferred, failed, complete, cancelled, unknown.\n"
            +"Без --progress предыдущее значение сохраняется; --progress unknown сбрасывает, complete ставит 100.";
        public static bool ValidID(string s) { return s!=null && Regex.IsMatch(s,@"\A[A-Za-z0-9._-]{1,80}\z",RegexOptions.CultureInvariant); }
        public static string Now() { return DateTime.UtcNow.ToString("o",CultureInfo.InvariantCulture); }
        private static void ValidateTitle(string title) {
            if(String.IsNullOrWhiteSpace(title)||title.Length>200) throw new ArgumentException("Название: от 1 до 200 символов.");
        }
        private static Dictionary<string,string> Opt(string[] args,int start,string[] allowed) {
            HashSet<string> good=new HashSet<string>(allowed,StringComparer.Ordinal);
            Dictionary<string,string> d=new Dictionary<string,string>(StringComparer.Ordinal);
            for(int i=start;i<args.Length;i+=2) {
                if(i+1>=args.Length || !good.Contains(args[i]) || d.ContainsKey(args[i])) throw new ArgumentException("Неизвестный или неполный параметр: "+args[i]);
                d.Add(args[i],args[i+1]);
            }
            return d;
        }
        private static string Limit(string v,int n) {
            if(v.Length>n) throw new ArgumentException("Слишком длинное значение параметра. Максимум: "+n);
            return v;
        }
        private static int ParseInt(string s,int min,int max) {
            int n; if(!Int32.TryParse(s,NumberStyles.None,CultureInfo.InvariantCulture,out n)||n<min||n>max) throw new ArgumentException("Ожидается число от "+min+" до "+max+".");
            return n;
        }
        public static string Run(string[] args, Store store) {
            if(args.Length==0 || args[0]=="help" || args[0]=="--help") return Help;
            if(args[0]=="bootstrap") {
                if(args.Length!=1) throw new ArgumentException(Help);
                return "Локальная база готова.";
            }
            if(args[0]=="show") {
                if(args.Length!=1) throw new ArgumentException(Help);
                return Store.Serializer().Serialize(store.Read());
            }
            if(args[0]=="project") {
                if(args.Length<3 || !ValidID(args[1])) throw new ArgumentException(Help);
                ValidateTitle(args[2]);
                Dictionary<string,string> o=Opt(args,3,new string[]{"--detail"});
                store.Update(delegate(State s) {
                    ProjectRecord p;
                    if(!s.projects.TryGetValue(args[1],out p)) p=new ProjectRecord{id=args[1],detail=""};
                    p.title=args[2]; p.updated=Now();
                    if(o.ContainsKey("--detail")) p.detail=Limit(o["--detail"],4000);
                    s.projects[p.id]=p;
                });
                return "Проект обновлён: "+args[1];
            }
            if(args[0]=="task") {
                if(args.Length<4 || !ValidID(args[1]) || !Statuses.Contains(args[3])) throw new ArgumentException(Help);
                ValidateTitle(args[2]); string id=args[1],status=args[3];
                Dictionary<string,string> o=Opt(args,4,new string[]{"--detail","--progress","--tool","--system","--eta-seconds","--resume-prompt","--project","--scheduled-at","--schedule-title"});
                if(o.ContainsKey("--tool")&&o.ContainsKey("--system")) throw new ArgumentException("Укажи либо --tool, либо --system.");
                int? progress=null, eta=null;
                bool hasProgress=o.ContainsKey("--progress");
                if(hasProgress && o["--progress"]!="unknown") {
                    progress=ParseInt(o["--progress"],0,100);
                    if(progress.Value==100 && status!="complete") throw new ArgumentException("100% допустимы только при complete.");
                }
                bool hasScheduled=o.ContainsKey("--scheduled-at");
                string scheduled=null;
                if(hasScheduled && o["--scheduled-at"]!="unknown") {
                    DateTimeOffset Parsed;
                    if(!TryScheduledDate(o["--scheduled-at"],out Parsed)) throw new ArgumentException("Дата: ISO 8601 с часовым поясом (например 2030-01-02T18:00:00+03:00), либо unknown.");
                    scheduled=Parsed.ToString("o",CultureInfo.InvariantCulture);
                }
                bool hasScheduleTitle=o.ContainsKey("--schedule-title");
                if(hasScheduleTitle && hasScheduled && scheduled==null) throw new ArgumentException("Нельзя задать подпись при сбросе даты.");
                string scheduleTitle=hasScheduleTitle?Limit(o["--schedule-title"],200):null;
                bool hasEta=o.ContainsKey("--eta-seconds");
                if(hasEta) { int n=ParseInt(o["--eta-seconds"],0,604800); if(n!=0) eta=n; }
                if(o.ContainsKey("--project")&&!ValidID(o["--project"])) throw new ArgumentException("Некорректный ID проекта.");
                store.Update(delegate(State s) {
                    TaskRecord t;
                    if(!s.tasks.TryGetValue(id,out t)) t=new TaskRecord{id=id,detail="",tool="",created=Now()};
                    bool wasComplete=t.status=="complete";
                    t.title=args[2]; t.status=status; t.updated=Now();
                    if(status!="complete" && !hasProgress && (wasComplete || t.progress==100)) t.progress=null;
                    if(hasProgress) t.progress=progress;
                    if(status=="complete") { t.progress=100; t.etaSeconds=null; }
                    else if(hasEta) t.etaSeconds=eta;
                    if(o.ContainsKey("--detail")) t.detail=Limit(o["--detail"],4000);
                    if(o.ContainsKey("--tool")) t.tool=Limit(o["--tool"],80);
                    if(o.ContainsKey("--system")) t.tool=Limit(o["--system"],80);
                    if(o.ContainsKey("--project")) t.project=o["--project"];
                    if(o.ContainsKey("--resume-prompt")) t.resume=Limit(o["--resume-prompt"],4000);
                    if(hasScheduleTitle) {
                        DateTimeOffset check;
                        if(!TryScheduledDate(hasScheduled?scheduled:t.scheduledAt,out check))
                            throw new ArgumentException("Сначала укажите явную дату через --scheduled-at.");
                    }
                    if(hasScheduled) t.scheduledAt=scheduled;
                    if(hasScheduleTitle) t.scheduleTitle=scheduleTitle;
                    else if(hasScheduled && scheduled==null) t.scheduleTitle=null;
                    s.tasks[id]=t; s.lastTaskWrite=t.updated;
                });
                return "Обновлено: "+id+" · "+status+" · verified:true";
            }
            throw new ArgumentException(Help);
        }
        private static void Require(bool good,string description) { if(!good) throw new Exception("FAIL: "+description); }
        public static string SelfTest() {
            string root=Path.Combine(Path.GetTempPath(),"dotster-test-"+Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(root);
            try {
                Store a=new Store(Path.Combine(root,"A")), b=new Store(Path.Combine(root,"B"));
                Require(a.Read().tasks.Count==0 && b.Read().tasks.Count==0,"новые базы пустые");
                Run(new string[]{"project","p","Проект","--detail","Описание"},a);
                Require(a.Read().lastTaskWrite==null,"проект не подтверждает связь");
                string proof=Run(new string[]{"task","test","Тест","running","--progress","25","--project","p","--tool","Blender","--eta-seconds","120"},a);
                string last=a.Read().lastTaskWrite; DateTimeOffset sent;
                Require(proof.Contains("verified:true") && TryScheduledDate(last,out sent) && Math.Abs((DateTimeOffset.UtcNow-sent).TotalSeconds)<3,"подтверждённая запись");
                Run(new string[]{"show"},a);Require(a.Read().lastTaskWrite==last,"чтение не обновляет связь");
                Run(new string[]{"task","test","Тест","running","--detail","Промежуточный этап"},a);
                State s=a.Read(); Require(s.tasks.Count==1 && s.tasks["test"].progress==25 && s.tasks["test"].etaSeconds==120 && s.tasks["test"].tool=="Blender","сохранение прогресса и полей");
                Run(new string[]{"task","test","Тест","review"},a);
                Require(a.Read().tasks["test"].progress==25,"проверка не теряет прогресс");
                Run(new string[]{"task","test","Тест","complete"},a);
                Require(a.Read().tasks["test"].progress==100 && !a.Read().tasks["test"].etaSeconds.HasValue,"завершение");
                Run(new string[]{"task","test","Тест","running","--progress","unknown"},a);
                Require(!a.Read().tasks["test"].progress.HasValue,"явный сброс");
                Run(new string[]{"task","test","Тест","deferred","--resume-prompt","Продолжить"},a);
                Require(a.Read().tasks["test"].resume=="Продолжить","продолжение");
                bool rejected=false; try{Run(new string[]{"task","test","Тест","running","--progress","125"},a);}catch(ArgumentException){rejected=true;}
                Require(rejected && a.Read().tasks["test"].status=="deferred","ошибка не меняет базу");
                Require(b.Read().tasks.Count==0 && b.Read().projects.Count==0,"изоляция");
                Run(new string[]{"task","test","Тест","queued","--scheduled-at","2030-01-03T00:30:00+03:00","--schedule-title","Созвон"},a);
                DateTimeOffset dd;TaskRecord dated=a.Read().tasks["test"];
                Require(TryScheduledDate(dated.scheduledAt,out dd) && dd.Offset==TimeSpan.FromHours(3) && dated.scheduleTitle=="Созвон","дата и часовой пояс");
                Require(ScheduledOn(a.Read(),dd.LocalDateTime.Date).Count()==1,"календарь показывает явную дату");
                Run(new string[]{"task","test","Тест","queued","--detail","Сохранить дату"},a);
                Require(a.Read().tasks["test"].scheduledAt==dated.scheduledAt,"обновление сохраняет дату");
                bool zoneless=false;
                try{Run(new string[]{"task","test","Тест","queued","--scheduled-at","2030-01-03T00:30:00"},a);}catch(ArgumentException){zoneless=true;}
                Require(zoneless && a.Read().tasks["test"].scheduledAt==dated.scheduledAt,"без часового пояса состояние не меняется");
                Run(new string[]{"task","test","Тест","complete"},a);
                Require(!ScheduledOn(a.Read(),dd.LocalDateTime.Date).Any(),"завершённая задача не в расписании");
                Run(new string[]{"task","test","Тест","queued","--scheduled-at","unknown"},a);
                Require(a.Read().tasks["test"].scheduledAt==null && a.Read().tasks["test"].scheduleTitle==null,"сброс явной даты");
                bool noDate=false, invalidClear=false;
                try{Run(new string[]{"task","test","Тест","queued","--schedule-title","Без даты"},a);}catch(ArgumentException){noDate=true;}
                try{Run(new string[]{"task","test","Тест","queued","--scheduled-at","unknown","--schedule-title","Недопустимо"},a);}catch(ArgumentException){invalidClear=true;}
                Require(noDate && invalidClear && a.Read().tasks["test"].scheduleTitle==null,"подпись без даты отклоняется");
                // Multiple real writers using separate Store instances, no lost card.
                Exception failure=null; object guard=new object(); List<Thread> workers=new List<Thread>();
                for(int i=0;i<8;i++){int n=i; Thread t=new Thread(delegate(){try{Store c=new Store(a.DirectoryPath);Run(new string[]{"task","worker"+n,"Параллельная задача","queued"},c);}catch(Exception e){lock(guard){failure=e;}}});workers.Add(t);t.Start();}
                foreach(Thread worker in workers) worker.Join();
                Require(failure==null && a.Read().tasks.Count==9,"параллельные локальные записи");
                Store corrupted=new Store(Path.Combine(root,"corrupt"));
                string broken="{invalid}";
                File.WriteAllText(corrupted.StatePath,broken,new UTF8Encoding(false));
                bool stopped=false;try{new Store(corrupted.DirectoryPath);}catch(Exception){stopped=true;}
                Require(stopped && File.ReadAllText(corrupted.StatePath)==broken,"повреждённая база не сброшена");
                // Ensure persisted JSON is readable through the actual show entry.
                Require(Run(new string[]{"show"},a).Contains("worker7"),"show");
                return "PASS: пустые независимые базы; проект; создание/обновление/завершение; сохранение и сброс процента; отложенная задача; отклонение неверной команды; 8 параллельных записей; сохранение повреждённой базы; явная дата/часовой пояс/сброс; подтверждённая запись без ложного heartbeat; show.";
            } finally { Directory.Delete(root,true); }
        }
        public static bool Done(TaskRecord t){return t.status=="complete"||t.status=="cancelled";}
        public static List<TaskRecord> Sorted(State s) { return s.tasks.Values.OrderByDescending(x=>x.updated,StringComparer.Ordinal).ToList(); }
        public static string Label(string status) {
            switch(status){
                case "running":return "В работе"; case "queued":return "В очереди"; case "review":return "На проверке";
                case "waiting":return "Жду ответа"; case "blocked":return "Заблокировано"; case "deferred":return "Отложено";
                case "failed":return "Ошибка"; case "complete":return "Готово"; case "cancelled":return "Отменено"; default:return "Статус неизвестен";
            }
        }
    }
}
