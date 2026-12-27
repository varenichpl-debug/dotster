using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Text;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Windows.Forms;

namespace Dotster {
    public static class Palette {
        public static Color Bg,Surface,Border,Ink,Grey,Accent,Wire,Wait,Review,Red,Weak,Bar,Eyes,Star;
        public static bool Light;
        static Palette() { Use(false); }
        public static void Use(bool light) {
            Light=light;
            Bg=light?Color.FromArgb(238,240,246):Color.FromArgb(33,37,48);
            Surface=light?Color.FromArgb(249,249,253):Color.FromArgb(50,53,64);
            Border=light?Color.FromArgb(207,210,226):Color.FromArgb(78,83,100);
            Ink=light?Color.FromArgb(27,30,44):Color.FromArgb(237,236,245);
            Grey=light?Color.FromArgb(74,81,104):Color.FromArgb(176,183,199);
            Accent=Color.FromArgb(164,140,196);
            Wire=light?Color.FromArgb(145,67,16):Color.FromArgb(246,164,92);
            Wait=light?Color.FromArgb(24,92,139):Color.FromArgb(128,183,236);
            Review=light?Color.FromArgb(12,101,83):Color.FromArgb(150,225,209);
            Red=light?Color.FromArgb(157,43,60):Color.FromArgb(243,134,148);
            Weak=Blend(Bg,Ink,.15f);
            Bar=light?Color.FromArgb(229,230,241):Color.FromArgb(26,29,39);
            Eyes=Color.FromArgb(41,32,55);
            Star=light?Color.FromArgb(72,79,115):Color.FromArgb(237,235,222);
        }
        public static Color Group(int g) {
            switch(g) {
                case 0:return Light?Color.FromArgb(89,52,137):Color.FromArgb(195,166,240);
                case 1:return Light?Color.FromArgb(127,74,14):Color.FromArgb(231,181,113);
                case 2:return Review;case 3:return Red;case 4:return Wait;
                case 6:return Wire;default:return Grey;
            }
        }
        public static Color Edge(string status) {
            switch(status) {
                case "running":return Wire;case "review":case "complete":return Review;
                case "failed":case "blocked":return Red;case "unknown":return Grey;
                case "deferred":return Group(1);case "queued":return Group(0);
                default:return Wait;
            }
        }
        public static Color Blend(Color a,Color b,float t) {
            return Color.FromArgb((int)(a.R+(b.R-a.R)*t),(int)(a.G+(b.G-a.G)*t),(int)(a.B+(b.B-a.B)*t));
        }
    }

    public sealed class StageCanvas : Control {
        private class Hit {
            public RectangleF Box;
            public Action Action;
            public Hit(RectangleF r,Action a){Box=r;Action=a;}
        }
        private sealed class CardPos {
            public TaskRecord Task;
            public RectangleF Box;
            public bool Right;
            public CardPos(TaskRecord t,RectangleF box,bool right){Task=t;Box=box;Right=right;}
        }
        private readonly StudioWindow owner;
        private readonly List<Hit> hits=new List<Hit>();
        private State state=new State();
        private string error;
        private float leftScroll,rightScroll,historyScroll,dpi=1,leftMax,rightMax,historyMax;
        private bool mini;
        private readonly bool[] expanded=new bool[6];
        private static readonly string[] GroupLabels={"Запланировано","Отложенные","На проверке","Проблема","Жду ответа","Статус неизвестен"};
        private static readonly string[] GroupIcons={"▦","Ⅱ","✓","!","…","?"};
        private readonly Font fs10=new Font("Segoe UI",10,FontStyle.Regular,GraphicsUnit.Pixel),
            fs11=new Font("Segoe UI",11,FontStyle.Regular,GraphicsUnit.Pixel),
            fs11b=new Font("Segoe UI Semibold",11,FontStyle.Bold,GraphicsUnit.Pixel),
            fs13=new Font("Segoe UI Semibold",13,FontStyle.Bold,GraphicsUnit.Pixel),
            fs15=new Font("Segoe UI Semibold",15,FontStyle.Bold,GraphicsUnit.Pixel),
            fs18=new Font("Segoe UI Semibold",18,FontStyle.Bold,GraphicsUnit.Pixel),
            fs22=new Font("Segoe UI Semibold",22,FontStyle.Bold,GraphicsUnit.Pixel);

        public StageCanvas(StudioWindow host) {
            owner=host;
            DoubleBuffered=true; ResizeRedraw=true; TabStop=true;
            SetStyle(ControlStyles.AllPaintingInWmPaint|ControlStyles.OptimizedDoubleBuffer|ControlStyles.UserPaint|ControlStyles.ResizeRedraw,true);
            BackColor=Palette.Bg; ForeColor=Palette.Ink;
            AccessibleName="Панель Dotster. Ввод переключает мини-режим. F5 обновляет.";
        }
        public void SetState(State s,string message){state=s??new State();error=message;Invalidate();}
        public void SetMini(bool value){mini=value;leftScroll=rightScroll=historyScroll=0;Invalidate();}
        protected override void OnPaintBackground(PaintEventArgs e) { }
        private static RectangleF R(float x,float y,float w,float h){return new RectangleF(x,y,Math.Max(0,w),Math.Max(0,h));}
        private static GraphicsPath RoundRect(RectangleF r,float radius) {
            float d=Math.Min(radius*2,Math.Min(r.Width,r.Height));GraphicsPath p=new GraphicsPath();
            if(d<=0){p.AddRectangle(r);return p;}
            p.AddArc(r.X,r.Y,d,d,180,90);p.AddArc(r.Right-d,r.Y,d,d,270,90);
            p.AddArc(r.Right-d,r.Bottom-d,d,d,0,90);p.AddArc(r.X,r.Bottom-d,d,d,90,90);p.CloseFigure();return p;
        }
        private static void Fill(Graphics g,RectangleF r,Color color,float radius=0) {
            using(SolidBrush b=new SolidBrush(color)) {
                if(radius>0){using(GraphicsPath p=RoundRect(r,radius)){g.FillPath(b,p);}}else g.FillRectangle(b,r);
            }
        }
        private static void Stroke(Graphics g,RectangleF r,Color color,float radius=8) {
            using(Pen p=new Pen(color,1)) using(GraphicsPath path=RoundRect(r,radius)) g.DrawPath(p,path);
        }
        private static void WriteText(Graphics g,string value,Font font,Color color,RectangleF area,bool center=false,bool wrap=false) {
            if(String.IsNullOrEmpty(value)||area.Width<=0||area.Height<=0)return;
            using(Brush brush=new SolidBrush(color)) using(StringFormat f=new StringFormat(StringFormat.GenericDefault)) {
                f.Alignment=center?StringAlignment.Center:StringAlignment.Near;f.LineAlignment=StringAlignment.Near;
                f.Trimming=StringTrimming.EllipsisCharacter;
                f.FormatFlags=StringFormatFlags.LineLimit|(wrap?(StringFormatFlags)0:StringFormatFlags.NoWrap);
                g.DrawString(value,font,brush,area,f);
            }
        }
        private static string Percent(TaskRecord t){return t.progress.HasValue?t.progress.Value+"%":"";}
        private static PointF Lerp(PointF a,PointF b,float t){return new PointF(a.X+(b.X-a.X)*t,a.Y+(b.Y-a.Y)*t);}
        private static GraphicsPath Hex(RectangleF r) {
            PointF[] v=new PointF[6];
            for(int i=0;i<6;i++) {
                double a=(i*60-90)*Math.PI/180;
                v[i]=new PointF(r.X+r.Width*(0.5f+(float)Math.Cos(a)*0.55f),r.Y+r.Height*(0.5f+(float)Math.Sin(a)*0.50f));
            }
            GraphicsPath p=new GraphicsPath();
            for(int i=0;i<6;i++) {
                PointF before=Lerp(v[i],v[(i+5)%6],0.23f),after=Lerp(v[i],v[(i+1)%6],0.23f);
                if(i==0)p.StartFigure();
                else p.AddLine(p.GetLastPoint(),before);
                p.AddBezier(before,Lerp(before,v[i],0.75f),Lerp(after,v[i],0.75f),after);
            }
            p.CloseFigure();return p;
        }
        private void Avatar(Graphics g,RectangleF box) {
            using(SolidBrush b=new SolidBrush(Palette.Accent)) using(GraphicsPath p=Hex(box)) g.FillPath(b,p);
            float eyeW=box.Width*0.095f,eyeH=box.Height*0.155f,eyeY=box.Y+box.Height*0.445f;
            Fill(g,R(box.X+box.Width*0.34f,eyeY,eyeW,eyeH),Palette.Eyes,eyeW/2);
            Fill(g,R(box.X+box.Width*0.565f,eyeY,eyeW,eyeH),Palette.Eyes,eyeW/2);
            hits.Add(new Hit(box,delegate(){owner.ToggleMini();}));
        }
        private void Stars(Graphics g,float w,float h) {
            using(SolidBrush a=new SolidBrush(Color.FromArgb(Palette.Light?78:93,Palette.Star)))
            using(SolidBrush b=new SolidBrush(Color.FromArgb(Palette.Light?32:42,Palette.Star)))
            using(Pen cross=new Pen(Color.FromArgb(Palette.Light?34:66,Palette.Star),.55f)) {
                for(int i=0;i<164;i++){
                    float x=((i*73+19)%997)/997f*w,y=((i*137+71)%991)/991f*h,s=i%11==0?1.7f:0.9f;
                    g.FillEllipse(i%11==0?a:b,x,y,s,s);
                    if(i%23==0){g.DrawLine(cross,x-1.6f,y+.6f,x+2.7f,y+.6f);g.DrawLine(cross,x+.6f,y-1.6f,x+.6f,y+2.7f);}
                }
            }
        }
        private void GroupPanels(Graphics g,List<TaskRecord> left,RectangleF clip,RectangleF avatar) {
            var groups=left.GroupBy(Commands.Group).OrderBy(z=>z.Key).ToList();
            float full=0;foreach(var group in groups) full+=43+(expanded[group.Key]?group.Count()*144:0);
            leftMax=Math.Max(0,full-clip.Height);
            leftScroll=Math.Max(0,Math.Min(leftMax,leftScroll));
            float y=clip.Y+Math.Max(0,(clip.Height-full)*.49f)-leftScroll;
            foreach(var group in groups) {
                int key=group.Key;Color c=Palette.Group(key);
                RectangleF header=R(clip.X,y,clip.Width,37);
                if(header.Bottom>clip.Top && header.Top<clip.Bottom) {
                    float ey=Math.Max(clip.Top,Math.Min(clip.Bottom,header.Y+header.Height*.5f));
                    using(Pen pen=new Pen(Color.FromArgb(178,c),1.25f)){
                        pen.DashStyle=DashStyle.Dash;
                        g.DrawBezier(pen,new PointF(header.Right,ey),new PointF(header.Right+18,ey),
                            new PointF(avatar.Left-22,avatar.Y+avatar.Height*.43f+key*3),new PointF(avatar.Left-3,avatar.Y+avatar.Height*.43f+key*3));
                    }
                }
                GraphicsState hold=g.Save();g.SetClip(clip);
                if(header.Bottom>clip.Top && header.Top<clip.Bottom){
                    Fill(g,header,Palette.Blend(Palette.Surface,c,Palette.Light ? .13f : .22f),10);
                    Stroke(g,header,Palette.Blend(Palette.Surface,c,.72f),10);
                    WriteText(g,GroupIcons[key],fs13,c,R(header.X+8,header.Y+10,19,21),true);
                    WriteText(g,GroupLabels[key],fs13,c,R(header.X+30,header.Y+10,header.Width-77,20));
                    WriteText(g,group.Count().ToString(),fs13,c,R(header.Right-45,header.Y+10,23,20),true);
                    WriteText(g,expanded[key]?"−":"⌄",fs13,c,R(header.Right-21,header.Y+10,14,20),true);
                    RectangleF hit=RectangleF.Intersect(clip,header);
                    if(hit.Width>0&&hit.Height>0)hits.Add(new Hit(hit,delegate(){expanded[key]=!expanded[key];Invalidate();}));
                }
                y+=43;
                if(expanded[key]) foreach(TaskRecord t in group) {
                    RectangleF r=R(clip.X+3,y,clip.Width-6,134);
                    if(r.Bottom>clip.Top && r.Top<clip.Bottom)Card(g,new CardPos(t,r,false),clip);
                    y+=144;
                }
                g.Restore(hold);
            }
        }
        private void Card(Graphics g,CardPos c,RectangleF clip) {
            TaskRecord t=c.Task;RectangleF b=c.Box;Color edge=Palette.Edge(t.status);
            Fill(g,b,t.status=="review"?Palette.Bg:Palette.Surface,13);
            Stroke(g,b,Palette.Blend(Palette.Surface,edge,t.status=="review"?0.85f:0.28f),13);
            string pct=Percent(t);
            WriteText(g,Commands.Label(t.status).ToUpperInvariant(),fs10,edge,R(b.X+12,b.Y+10,b.Width-(pct.Length>0?68:22),15));
            if(pct.Length>0){SizeF p=g.MeasureString(pct,fs18); WriteText(g,pct,fs18,Palette.Ink,R(b.Right-p.Width-12,b.Y+8,p.Width+6,25));}
            WriteText(g,t.title,fs15,Palette.Ink,R(b.X+12,b.Y+31,b.Width-24,37),false,true);
            WriteText(g,t.detail,fs11,Palette.Grey,R(b.X+12,b.Y+70,b.Width-24,29),false,true);
            if(t.progress.HasValue){
                Fill(g,R(b.X+12,b.Bottom-17,b.Width-24,3),Palette.Weak,1.5f);
                if(t.progress.Value>0)Fill(g,R(b.X+12,b.Bottom-17,(b.Width-24)*t.progress.Value/100f,3),edge,1.5f);
            }
            string info=t.tool??"";
            if(t.etaSeconds.HasValue&&t.status=="running"){
                if(info.Length>0)info+="  ·  ";
                info+="≈ "+Math.Max(1,(int)Math.Ceiling(t.etaSeconds.Value/60.0))+" мин";
            }
            WriteText(g,info,fs10,Palette.Grey,R(b.X+12,b.Bottom-31,b.Width-24,14));
            RectangleF hit=RectangleF.Intersect(clip,b);if(hit.Width>0&&hit.Height>0)hits.Add(new Hit(hit,delegate(){owner.ShowTask(t.id);}));
        }
        private List<CardPos> CardLayout(List<TaskRecord> list,RectangleF clip,float scroll,bool right) {
            List<CardPos> result=new List<CardPos>();
            for(int i=0;i<list.Count;i++) {
                RectangleF r=R(clip.X,clip.Y+i*144-scroll,clip.Width,134);
                if(r.Bottom>clip.Y && r.Y<clip.Bottom)result.Add(new CardPos(list[i],r,right));
            }
            return result;
        }
        private void Wire(Graphics g,RectangleF avatar,CardPos item,RectangleF clip) {
            float ey=Math.Max(clip.Y+3,Math.Min(clip.Bottom-3,item.Box.Y+item.Box.Height/2));
            float ax=item.Right?avatar.Right:avatar.Left, ay=avatar.Y+avatar.Height/2;
            float ex=item.Right?item.Box.Left:item.Box.Right,mid=(ax+ex)/2;
            Color color=item.Right?Palette.Wire:Palette.Wait;
            using(Pen pen=new Pen(Palette.Blend(Palette.Bg,color,item.Right ? .80f : .55f),item.Right?1.8f:1.2f)){
                pen.StartCap=LineCap.Round;pen.EndCap=LineCap.Round;
                if(!item.Right)pen.DashStyle=DashStyle.Dash;
                g.DrawBezier(pen,new PointF(ax,ay),new PointF(mid,ay),new PointF(mid,ey),new PointF(ex,ey));
            }
            using(Brush b=new SolidBrush(color))g.FillEllipse(b,ex-2.5f,ey-2.5f,5,5);
        }
        private void PaintMini(Graphics g,float w,float h,List<TaskRecord> current) {
            RectangleF a=R((w-105)/2,27,105,105);Avatar(g,a);
            string label=current.Count==0?"В ожидании":current.Count==1?(current[0].status=="running"?"В работе":Commands.Label(current[0].status)):"Задач: "+current.Count;
            WriteText(g,label,fs13,Palette.Ink,R(10,144,w-20,20),true);
            for(int i=0;i<Math.Min(2,current.Count);i++) {
                TaskRecord t=current[i];string s=t.title+(t.progress.HasValue?"  ·  "+Percent(t):"");
                WriteText(g,s,fs11,Palette.Grey,R(10,168+i*18,w-20,18),true);
            }
            if(error!=null)WriteText(g,"База недоступна · F5",fs10,Palette.Wire,R(10,h-20,w-20,16),true);
        }
        protected override void OnPaint(PaintEventArgs e) {
            Graphics g=e.Graphics;dpi=Math.Max(1,g.DpiX/96f);g.ScaleTransform(dpi,dpi);
            g.SmoothingMode=SmoothingMode.AntiAlias;g.TextRenderingHint=TextRenderingHint.AntiAliasGridFit;
            float w=ClientSize.Width/dpi,h=ClientSize.Height/dpi;g.Clear(Palette.Bg);hits.Clear();Stars(g,w,h);
            List<TaskRecord> sorted=Commands.Sorted(state);
            List<TaskRecord> active=sorted.Where(t=>!Commands.Done(t)).ToList();
            List<TaskRecord> done=sorted.Where(Commands.Done).Take(5).ToList();
            if(mini){PaintMini(g,w,h,active);return;}
            float bodyTop=28;
            if(error!=null){
                WriteText(g,"База: "+error,fs11,Palette.Wire,R(16,8,w-32,19));bodyTop=45;
            }
            float bodyBottom=Math.Max(bodyTop+80,h-89);
            float size=Math.Max(84,Math.Min(152,Math.Min(w*0.19f,(bodyBottom-bodyTop)*0.40f)));
            float centerY=(bodyTop+bodyBottom)/2-12, ax=(w-size)/2;
            RectangleF avatar=R(ax,centerY-size/2,size,size);
            float cw=Math.Max(130,ax-45-18);
            RectangleF l=R(16,bodyTop+22,cw,Math.Max(30,bodyBottom-bodyTop-22)), r=R(w-cw-16,bodyTop+22,cw,Math.Max(30,bodyBottom-bodyTop-22));
            List<TaskRecord> waiting=active.Where(t=>t.status!="running").ToList(),running=active.Where(t=>t.status=="running").ToList();
            rightMax=Math.Max(0,running.Count*144-10-r.Height);
            rightScroll=Math.Max(0,Math.Min(rightMax,rightScroll));
            List<CardPos> right=CardLayout(running,r,rightScroll,true);
            if(running.Count>0) WriteText(g,"В РАБОТЕ · "+running.Count,fs10,Palette.Wire,R(r.X,bodyTop,r.Width,19));
            if(waiting.Count>0)GroupPanels(g,waiting,l,avatar);
            else {leftScroll=leftMax=0;}
            foreach(CardPos c in right) Wire(g,avatar,c,r);
            GraphicsState mark=g.Save();g.SetClip(r);foreach(CardPos c in right)Card(g,c,r);g.Restore(mark);
            Avatar(g,avatar);
            string caption=active.Count==0?"В ожидании":active.Count>1?"Задач: "+active.Count:(active[0].status=="running"?"В работе":Commands.Label(active[0].status));
            WriteText(g,caption,fs13,Palette.Ink,R(ax-30,avatar.Bottom+14,size+60,22),true);
            WriteText(g,"Локальная панель задач",fs10,Palette.Grey,R(ax-45,avatar.Bottom+37,size+90,22),true);
            if(leftMax>0)WriteText(g,"↕",fs13,Palette.Grey,R(l.Right-14,bodyTop,15,20));
            if(rightMax>0)WriteText(g,"↕",fs13,Palette.Grey,R(r.Right-14,bodyTop,15,20));
            Fill(g,R(16,h-82,w-32,76),Palette.Surface,14);
            WriteText(g,"ГОТОВО",fs11b,Palette.Grey,R(29,h-71,105,20));
            WriteText(g,"История",fs11,Palette.Grey,R(w-89,h-71,65,20));
            hits.Add(new Hit(R(w-87,h-78,76,27),delegate(){owner.ShowHistory();}));
            RectangleF hist=R(29,h-43,w-58,34);
            historyMax=Math.Max(0,done.Count*202-hist.Width);historyScroll=Math.Max(0,Math.Min(historyMax,historyScroll));
            if(done.Count==0)WriteText(g,"Пока нет завершённых задач",fs11,Palette.Grey,R(29,h-39,w-58,26));
            else{
                mark=g.Save();g.SetClip(hist);
                for(int i=0;i<done.Count;i++){
                    TaskRecord t=done[i];RectangleF box=R(hist.X+i*202-historyScroll,h-43,194,30);
                    Fill(g,box,Palette.Surface,8);WriteText(g,t.status=="complete"?"✓":"×",fs13,Palette.Edge(t.status),R(box.X+9,box.Y+7,17,18));
                    WriteText(g,t.title,fs11,Palette.Ink,R(box.X+27,box.Y+8,t.status=="complete"?117:158,16));
                    if(t.status=="complete")WriteText(g,"100%",fs10,Palette.Grey,R(box.Right-40,box.Y+8,37,16));
                    RectangleF hit=RectangleF.Intersect(hist,box); if(hit.Width>0)hits.Add(new Hit(hit,delegate(){owner.ShowTask(t.id);}));
                }
                g.Restore(mark);
            }
        }
        protected override void OnMouseDown(MouseEventArgs e) {
            Focus();if(e.Button!=MouseButtons.Left)return;
            PointF p=new PointF(e.X/dpi,e.Y/dpi);
            for(int i=hits.Count-1;i>=0;i--)if(hits[i].Box.Contains(p)){Action a=hits[i].Action;a();return;}
        }
        protected override void OnMouseMove(MouseEventArgs e) {
            PointF p=new PointF(e.X/dpi,e.Y/dpi);Cursor=hits.Any(z=>z.Box.Contains(p))?Cursors.Hand:Cursors.Default;
        }
        protected override void OnMouseWheel(MouseEventArgs e) {
            float x=e.X/dpi,y=e.Y/dpi,w=ClientSize.Width/dpi,h=ClientSize.Height/dpi;float delta=e.Delta/120f;
            if(y>=h-82)historyScroll=Math.Max(0,Math.Min(historyMax,historyScroll-delta*130));
            else if(x<w/2)leftScroll=Math.Max(0,Math.Min(leftMax,leftScroll-delta*100));
            else rightScroll=Math.Max(0,Math.Min(rightMax,rightScroll-delta*100));
            Invalidate();
        }
        protected override bool IsInputKey(Keys keyData) { return keyData==Keys.Enter || keyData==Keys.Space || base.IsInputKey(keyData); }
        protected override void OnKeyDown(KeyEventArgs e) {
            if(e.KeyCode==Keys.Enter||e.KeyCode==Keys.Space){owner.ToggleMini();e.Handled=true;}
            else if(e.KeyCode==Keys.F5){owner.Reload();e.Handled=true;}
            base.OnKeyDown(e);
        }
        protected override void Dispose(bool disposing) {
            if(disposing){fs10.Dispose();fs11.Dispose();fs11b.Dispose();fs13.Dispose();fs15.Dispose();fs18.Dispose();fs22.Dispose();}
            base.Dispose(disposing);
        }
    }

    public sealed class StudioWindow : Form {
        private Store store; private State current=new State();
        private FileSystemWatcher watcher;
        private readonly System.Windows.Forms.Timer debounce;
        private readonly StageCanvas stage;
        private readonly Panel bar;
        private readonly FlowLayoutPanel actions;
        private readonly Label lastWrite;
        private readonly System.Windows.Forms.Timer freshness;
        private bool mini;
        private Size previous;
        public StudioWindow(bool smoke=false){
            Text="Dotster";StartPosition=FormStartPosition.CenterScreen;
            Size=new Size(918,640);MinimumSize=new Size(700,445);
            AutoScaleMode=AutoScaleMode.Dpi;BackColor=Palette.Bg;ForeColor=Palette.Ink;KeyPreview=true;
            try{Icon=System.Drawing.Icon.ExtractAssociatedIcon(Application.ExecutablePath);}catch{}
            stage=new StageCanvas(this);stage.Dock=DockStyle.Fill;
            bar=new Panel{Dock=DockStyle.Top,Height=46,BackColor=Palette.Bar};
            actions=new FlowLayoutPanel{Dock=DockStyle.Right,Width=505,FlowDirection=FlowDirection.RightToLeft,WrapContents=false,Padding=new Padding(8,7,5,5),BackColor=Palette.Bar};
            actions.Controls.Add(Button("↻",42,delegate(){Reload();}));
            actions.Controls.Add(Button("История",84,delegate(){ShowHistory();}));
            actions.Controls.Add(Button("Отложено",90,delegate(){ShowDeferred();}));
            actions.Controls.Add(Button("Календарь",88,delegate(){ShowCalendar();}));
            actions.Controls.Add(Button("Карта",65,delegate(){ShowProjects();}));
            actions.Controls.Add(Button("Тема",62,delegate(){Palette.Use(!Palette.Light);ApplyTheme();}));
            bar.Controls.Add(actions);
            Label name=new Label{Text="◈  Dotster",AutoSize=true,Location=new Point(16,4),ForeColor=Palette.Ink,Font=new Font("Segoe UI Semibold",12,FontStyle.Bold,GraphicsUnit.Point)};
            bar.Controls.Add(name);
            lastWrite=new Label{Text="Нет записей",AutoSize=false,Size=new Size(158,16),Location=new Point(16,27),ForeColor=Palette.Grey,Font=new Font("Segoe UI",8,FontStyle.Regular,GraphicsUnit.Point)};
            bar.Controls.Add(lastWrite);Controls.Add(stage);Controls.Add(bar);
            freshness=new System.Windows.Forms.Timer{Interval=15000};freshness.Tick+=delegate{UpdateFreshness();};
            if(!smoke)freshness.Start();
            debounce=new System.Windows.Forms.Timer{Interval=140};debounce.Tick+=delegate{debounce.Stop();Reload();};
            if(!smoke)Shown+=delegate{Reload();stage.Focus();};
            FormClosed+=delegate{freshness.Stop();freshness.Dispose();debounce.Stop();debounce.Dispose();if(watcher!=null)watcher.Dispose();};
            KeyDown+=delegate(object sender,KeyEventArgs e){if(e.KeyCode==Keys.F5){Reload();e.Handled=true;}};
        }
        public void SmokeState(State value){current=value;stage.SetState(value,null);UpdateFreshness();}
        private Button Button(string label,int width,Action action){
            Button b=new Button{Text=label,Width=width,Height=31,Margin=new Padding(3,0,0,0),BackColor=Palette.Surface,ForeColor=Palette.Ink,FlatStyle=FlatStyle.Flat,Font=new Font("Segoe UI",9,FontStyle.Regular,GraphicsUnit.Point)};
            b.FlatAppearance.BorderSize=0;b.FlatAppearance.MouseOverBackColor=Palette.Border;b.Click+=delegate{action();};return b;
        }
        private void UpdateFreshness() {
            DateTimeOffset time;
            bool known=Commands.TryScheduledDate(current.lastTaskWrite,out time);
            double age=known?(DateTimeOffset.UtcNow-time.ToUniversalTime()).TotalSeconds:Double.MaxValue;
            bool fresh=known && age>=0 && age<=120;
            lastWrite.Text=known?(fresh?"Свежая запись · ":"Запись · ")+time.ToLocalTime().ToString("HH:mm"):"Нет записей";
            lastWrite.ForeColor=fresh?Palette.Edge("running"):Palette.Grey;
        }
        public void Reload() {
            try{
                if(store==null)store=new Store(Store.DefaultDirectory);
                current=store.Read(150);stage.SetState(current,null);UpdateFreshness();
                if(watcher==null)try{
                    watcher=new FileSystemWatcher(store.DirectoryPath,"state.json");
                    watcher.NotifyFilter=NotifyFilters.LastWrite|NotifyFilters.FileName|NotifyFilters.Size|NotifyFilters.CreationTime;
                    watcher.SynchronizingObject=this;
                    watcher.Changed+=Changed;watcher.Created+=Changed;watcher.Deleted+=Changed;watcher.Renamed+=delegate(object s,RenamedEventArgs e){ScheduleReload();};
                    watcher.Error+=delegate{if(watcher!=null){watcher.Dispose();watcher=null;}stage.SetState(current,"Автообновление недоступно; нажмите F5.");};
                    watcher.EnableRaisingEvents=true;
                }catch(Exception e){if(watcher!=null){watcher.Dispose();watcher=null;}stage.SetState(current,e.Message+" · F5");}
            }catch(Exception e){stage.SetState(current,e.Message);}
        }
        private void Changed(object sender,FileSystemEventArgs e){ScheduleReload();}
        private void ScheduleReload(){debounce.Stop();debounce.Start();}
        public void ToggleMini(){
            if(!mini){previous=Size;mini=true;MinimumSize=new Size(220,230);bar.Visible=false;stage.SetMini(true);Size=new Size(246,258);TopMost=true;}
            else{mini=false;TopMost=false;bar.Visible=true;stage.SetMini(false);MinimumSize=new Size(700,445);Size=previous;}
            stage.Focus();
        }
        private static string TaskDetail(TaskRecord t){
            StringBuilder sb=new StringBuilder();
            sb.AppendLine(t.title);sb.AppendLine(Commands.Label(t.status)+(t.progress.HasValue?" · "+t.progress.Value+"%":" · процент неизвестен"));
            if(!String.IsNullOrEmpty(t.detail))sb.AppendLine(t.detail);
            if(!String.IsNullOrEmpty(t.tool))sb.AppendLine("Инструмент, указанный исполнителем: "+t.tool);
            if(t.etaSeconds.HasValue && t.status=="running")sb.AppendLine("Примерное время: "+Math.Max(1,(int)Math.Ceiling(t.etaSeconds.Value/60.0))+" мин");
            if(!String.IsNullOrEmpty(t.project))sb.AppendLine("Проект: "+t.project);
            if(!String.IsNullOrEmpty(t.resume)){sb.AppendLine("Продолжение:");sb.AppendLine(t.resume);}
            DateTimeOffset appointment;if(Commands.TryScheduledDate(t.scheduledAt,out appointment)){
                sb.AppendLine("Запланировано: "+appointment.LocalDateTime.ToString("dd.MM.yyyy HH:mm"));
                if(!String.IsNullOrEmpty(t.scheduleTitle))sb.AppendLine(t.scheduleTitle);
            }
            DateTime d;if(DateTime.TryParse(t.updated,null,System.Globalization.DateTimeStyles.RoundtripKind,out d))sb.AppendLine("Обновлено: "+d.ToLocalTime().ToString("dd.MM.yyyy HH:mm"));
            return sb.ToString();
        }
        public void ShowTask(string id){TaskRecord t;if(current.tasks.TryGetValue(id,out t))ShowText("Задача",TaskDetail(t),t.resume);}
        public void ShowHistory(){ShowList("История",Commands.Sorted(current).Where(Commands.Done),"История пока пуста.");}
        public void ShowDeferred(){ShowList("Отложенные задачи",Commands.Sorted(current).Where(t=>t.status=="deferred"),"Нет отложенных задач.");}
        private void ShowList(string title,IEnumerable<TaskRecord> list,string empty){
            List<TaskRecord> rows=list.ToList();StringBuilder s=new StringBuilder();
            foreach(TaskRecord t in rows){s.Append(TaskDetail(t));s.AppendLine("──────────────────────────────────");s.AppendLine();}
            ShowText(title,rows.Count==0?empty:s.ToString(),null);
        }
        private void ApplyTheme() {
            BackColor=stage.BackColor=Palette.Bg;ForeColor=stage.ForeColor=Palette.Ink;
            bar.BackColor=actions.BackColor=Palette.Bar;
            foreach(Control c in bar.Controls)if(c is Label)c.ForeColor=Palette.Ink;UpdateFreshness();
            foreach(Control c in actions.Controls) {
                Button b=c as Button;if(b!=null){b.BackColor=Palette.Surface;b.ForeColor=Palette.Ink;b.FlatAppearance.MouseOverBackColor=Palette.Border;}
            }
            stage.Invalidate();
        }
        private Form NewView(string title,Size size){
            return new Form{Text=title,StartPosition=FormStartPosition.CenterParent,Size=size,MinimumSize=new Size(500,400),
                BackColor=Palette.Bg,ForeColor=Palette.Ink,ShowInTaskbar=false,AutoScaleMode=AutoScaleMode.Dpi,MinimizeBox=false};
        }
        private static ListBox DarkList(){
            return new ListBox{Dock=DockStyle.Fill,BackColor=Palette.Surface,ForeColor=Palette.Ink,BorderStyle=BorderStyle.FixedSingle,
                IntegralHeight=false,Font=new Font("Segoe UI",10,FontStyle.Regular,GraphicsUnit.Point)};
        }
        public void ShowProjects(){
            using(Form dialog=NewView("Карта проектов · Dotster",new Size(720,500))){
                var projects=current.projects.Values.OrderBy(x=>x.title,StringComparer.CurrentCultureIgnoreCase).ToList();
                var table=new TableLayoutPanel{Dock=DockStyle.Fill,Padding=new Padding(16),ColumnCount=2,RowCount=2};
                table.ColumnStyles.Add(new ColumnStyle(SizeType.Percent,36));table.ColumnStyles.Add(new ColumnStyle(SizeType.Percent,64));
                table.RowStyles.Add(new RowStyle(SizeType.Absolute,30));table.RowStyles.Add(new RowStyle(SizeType.Percent,100));
                table.Controls.Add(new Label{Text="●  ПРОЕКТЫ",Dock=DockStyle.Fill,ForeColor=Palette.Grey},0,0);
                table.Controls.Add(new Label{Text="↳  СВЯЗАННЫЕ ЗАДАЧИ",Dock=DockStyle.Fill,ForeColor=Palette.Grey},1,0);
                var nav=DarkList();var tasks=DarkList();
                var visible=new List<TaskRecord>();
                foreach(ProjectRecord p in projects)nav.Items.Add(p.title+" · "+current.tasks.Values.Count(t=>t.project==p.id));
                nav.Items.Add(projects.Count==0?"Пока нет проектов / без проекта":"Без проекта");
                nav.SelectedIndexChanged+=delegate{
                    if(nav.SelectedIndex<0)return;
                    string chosen=nav.SelectedIndex<projects.Count?projects[nav.SelectedIndex].id:null;
                    visible=Commands.Sorted(current).Where(t=>chosen!=null?t.project==chosen:(String.IsNullOrEmpty(t.project)||!current.projects.ContainsKey(t.project))).ToList();
                    tasks.Items.Clear();
                    foreach(TaskRecord t in visible) tasks.Items.Add(Commands.Label(t.status)+" · "+t.title);
                    if(visible.Count==0)tasks.Items.Add("Связанных задач нет.");
                };
                tasks.DoubleClick+=delegate{if(tasks.SelectedIndex>=0&&tasks.SelectedIndex<visible.Count)ShowTask(visible[tasks.SelectedIndex].id);};
                table.Controls.Add(nav,0,1);table.Controls.Add(tasks,1,1);dialog.Controls.Add(table);nav.SelectedIndex=0;
                dialog.ShowDialog(this);
            }
        }
        public void ShowCalendar(){
            using(Form dialog=NewView("Календарь · Dotster",new Size(680,560))){
                DateTime day=DateTime.Today;
                var month=new TableLayoutPanel{Dock=DockStyle.Top,Height=238,ColumnCount=7,RowCount=7,Padding=new Padding(12,4,12,4)};
                for(int i=0;i<7;i++){month.ColumnStyles.Add(new ColumnStyle(SizeType.Percent,100f/7));month.RowStyles.Add(new RowStyle(SizeType.Percent,100f/7));}
                var header=new FlowLayoutPanel{Dock=DockStyle.Top,Height=49,Padding=new Padding(13,9,10,5),BackColor=Palette.Bar};
                var caption=new Label{AutoSize=false,Width=165,Height=31,TextAlign=ContentAlignment.MiddleCenter,ForeColor=Palette.Ink};
                var list=DarkList();var pane=new TabControl{Dock=DockStyle.Fill};
                var schedule=new TabPage("Расписание"){BackColor=Palette.Bg};var history=new TabPage("Журнал"){BackColor=Palette.Bg};
                var journal=DarkList();var visible=new List<TaskRecord>();var allToday=new List<TaskRecord>();
                schedule.Controls.Add(list);history.Controls.Add(journal);pane.TabPages.Add(schedule);pane.TabPages.Add(history);
                Action redraw=null;
                redraw=delegate{
                    var prior=month.Controls.Cast<Control>().ToArray();month.Controls.Clear();foreach(Control ctl in prior)ctl.Dispose();
                    var culture=new System.Globalization.CultureInfo("ru-RU");
                    caption.Text=day.ToString("MMMM yyyy",culture);
                    string[] days={"Пн","Вт","Ср","Чт","Пт","Сб","Вс"};
                    for(int i=0;i<7;i++)month.Controls.Add(new Label{Text=days[i],TextAlign=ContentAlignment.MiddleCenter,Dock=DockStyle.Fill,ForeColor=Palette.Grey},i,0);
                    DateTime start=new DateTime(day.Year,day.Month,1);
                    int offset=((int)start.DayOfWeek+6)%7;
                    var marked=new HashSet<DateTime>(current.tasks.Values.Where(t=>!Commands.Done(t)).Select(t=>{DateTimeOffset d;return Commands.TryScheduledDate(t.scheduledAt,out d)?(DateTime?)d.LocalDateTime.Date:null;}).Where(d=>d.HasValue).Select(d=>d.Value));
                    for(int i=0;i<DateTime.DaysInMonth(day.Year,day.Month);i++){
                        DateTime cell=start.AddDays(i);int index=i+offset;
                        Button b=Button((i+1).ToString()+(marked.Contains(cell)?"  ·":""),44,delegate{day=cell;redraw();});
                        b.Dock=DockStyle.Fill;b.Margin=new Padding(2);
                        if(cell.Date==day.Date){b.BackColor=Palette.Blend(Palette.Surface,Palette.Accent,.3f);b.FlatAppearance.BorderSize=1;b.FlatAppearance.BorderColor=Palette.Accent;}
                        month.Controls.Add(b,index%7,index/7+1);
                    }
                    list.Items.Clear();journal.Items.Clear();visible=Commands.ScheduledOn(current,day).ToList();
                    foreach(TaskRecord t in visible){
                        DateTimeOffset sd;Commands.TryScheduledDate(t.scheduledAt,out sd);
                        list.Items.Add(sd.LocalDateTime.ToString("HH:mm")+" · "+(String.IsNullOrEmpty(t.scheduleTitle)?t.title:t.scheduleTitle));
                    }
                    if(visible.Count==0)list.Items.Add("На эту дату ничего не запланировано.");
                    allToday=Commands.Sorted(current).Where(t=>{DateTimeOffset created;return Commands.TryScheduledDate(t.created,out created)&&created.LocalDateTime.Date==day.Date;}).ToList();
                    foreach(TaskRecord t in allToday) journal.Items.Add(Commands.Label(t.status)+" · "+t.title);
                    if(allToday.Count==0)journal.Items.Add("В этот день задачи не создавались.");
                };
                list.DoubleClick+=delegate{if(list.SelectedIndex>=0&&list.SelectedIndex<visible.Count)ShowTask(visible[list.SelectedIndex].id);};
                journal.DoubleClick+=delegate{if(journal.SelectedIndex>=0&&journal.SelectedIndex<allToday.Count)ShowTask(allToday[journal.SelectedIndex].id);};
                header.Controls.Add(Button("‹",43,delegate{day=day.AddMonths(-1);redraw();}));header.Controls.Add(caption);
                header.Controls.Add(Button("›",43,delegate{day=day.AddMonths(1);redraw();}));
                header.Controls.Add(Button("Сегодня",90,delegate{day=DateTime.Today;redraw();}));
                dialog.Controls.Add(pane);dialog.Controls.Add(month);dialog.Controls.Add(header);redraw();dialog.ShowDialog(this);
            }
        }
        private void ShowText(string heading,string value,string resume){
            using(Form dialog=new Form{Text=heading,StartPosition=FormStartPosition.CenterParent,Size=new Size(560,435),MinimumSize=new Size(440,320),BackColor=Palette.Bg,ForeColor=Palette.Ink,MinimizeBox=false,MaximizeBox=false,ShowInTaskbar=false}){
                RichTextBox box=new RichTextBox{Dock=DockStyle.Fill,ReadOnly=true,Text=value,BackColor=Palette.Bg,ForeColor=Palette.Ink,BorderStyle=BorderStyle.None,Font=new Font("Segoe UI",10,FontStyle.Regular,GraphicsUnit.Point),DetectUrls=false,HideSelection=false};
                Panel pad=new Panel{Dock=DockStyle.Fill,Padding=new Padding(16),BackColor=Palette.Bg};pad.Controls.Add(box);
                FlowLayoutPanel buttons=new FlowLayoutPanel{Dock=DockStyle.Bottom,Height=47,FlowDirection=FlowDirection.RightToLeft,Padding=new Padding(10,7,8,7),BackColor=Palette.Surface};
                buttons.Controls.Add(Button("Закрыть",90,delegate(){dialog.Close();}));
                if(!String.IsNullOrEmpty(resume))buttons.Controls.Add(Button("Копировать продолжение",200,delegate(){try{Clipboard.SetText(resume);}catch(Exception e){MessageBox.Show(dialog,e.Message,"Буфер обмена");}}));
                dialog.Controls.Add(pad);dialog.Controls.Add(buttons);dialog.ShowDialog(this);
            }
        }
    }
    public static class GuiProgram {
        [DllImport("user32.dll")]private static extern bool SetProcessDPIAware();
        [STAThread] public static int Main(string[] args){
            Palette.Use(false);
            try{SetProcessDPIAware();}catch{}
            Application.EnableVisualStyles();Application.SetCompatibleTextRenderingDefault(false);
            if(args.Length==2&&args[0]=="--smoke"){
                try{
                    Smoke(args[1]);return 0;
                }catch(Exception e){try{File.WriteAllText(Path.Combine(args[1],"gui-smoke-error.txt"),e.ToString());}catch{} return 1;}
            }
            bool created;
            using(Mutex instance=new Mutex(true,@"Local\Dotster.Gui",out created)){
                if(!created){MessageBox.Show("Панель уже открыта.","Dotster",MessageBoxButtons.OK,MessageBoxIcon.Information);return 0;}
                try{Application.Run(new StudioWindow());}
                finally{instance.ReleaseMutex();}
            }
            return 0;
        }
        private static void Smoke(string output) {
            Directory.CreateDirectory(output);
            var demo=new State();
            string[] statuses={"queued","deferred","review","failed","waiting","unknown","running","complete"};
            for(int i=0;i<statuses.Length;i++){
                string id="example-"+i;demo.tasks[id]=new TaskRecord{id=id,title="Тестовая задача "+i,
                    detail="Иллюстрация состояния интерфейса",created=Commands.Now(),updated=Commands.Now(),status=statuses[i],progress=i==7?100:(int?)null};
            }
            foreach(bool light in new[]{false,true}){
                Palette.Use(light);
                using(var window=new StudioWindow(true)){
                    window.SmokeState(demo);window.ShowInTaskbar=false;
                    window.CreateControl();
                    foreach(Size sz in new[]{new Size(710,470),new Size(1050,640)}){
                        window.Size=sz;window.PerformLayout();
                        using(var image=new Bitmap(sz.Width,sz.Height)){
                            window.DrawToBitmap(image,new Rectangle(Point.Empty,sz));
                            Color bg=image.GetPixel(0,0);
                            int varied=0;
                            for(int x=5;x<sz.Width;x+=8)for(int y=5;y<sz.Height;y+=8)if(image.GetPixel(x,y).ToArgb()!=bg.ToArgb())varied++;
                            if(varied<70)throw new InvalidOperationException("Пустой тестовый снимок UI.");
                            image.Save(Path.Combine(output,(light?"light-":"dark-")+sz.Width+".png"));
                        }
                    }
                }
            }
            File.WriteAllText(Path.Combine(output,"gui-smoke.txt"),"PASS: four resized light and dark stage renders.");
        }
    }
}
