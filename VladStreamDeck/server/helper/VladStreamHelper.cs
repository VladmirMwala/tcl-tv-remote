// VladStream Deck Windows helper, used by the Node.js server for what Node can't do on its own:
//   serve                      long-running mode: reads one tab-separated request per line on stdin
//       thumb <in> <out> <px>    JPEG thumbnail of a photo or video (videos via the Windows Shell)
//       photo <in> <out> <px>    photo resized for the TV, EXIF rotation applied
//       meta  <in>               JSON: duration (s), width, height, taken (ISO date)
//   pick-folder                prints the chosen folder (modern Windows picker)
//   pick-files                 prints the chosen media files, one per line
// Build: csc /target:exe /out:VladStreamHelper.exe /r:System.Drawing.dll /r:System.Windows.Forms.dll /r:Microsoft.CSharp.dll VladStreamHelper.cs
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;
using System.Windows.Forms;

static class Program
{
    [STAThread]
    static int Main(string[] args)
    {
        Console.OutputEncoding = new UTF8Encoding(false);
        Console.InputEncoding = new UTF8Encoding(false);
        if (args.Length == 0) { Console.Error.WriteLine("usage: serve | pick-folder | pick-files"); return 2; }
        switch (args[0])
        {
            case "serve": Serve(); return 0;
            case "pick-folder": foreach (var p in Picker.Pick(true, false)) Console.WriteLine(p); return 0;
            case "pick-files": foreach (var p in Picker.Pick(false, true)) Console.WriteLine(p); return 0;
            case "thumb": Console.WriteLine(Media.Thumb(args[1], args[2], int.Parse(args[3]))); return 0;
            case "meta": Console.WriteLine(Media.Meta(args[1])); return 0;
            default: Console.Error.WriteLine("unknown command"); return 2;
        }
    }

    // One request per line: id \t op \t args... ; one reply per line: id \t ok|err \t payload
    static void Serve()
    {
        string line;
        while ((line = Console.ReadLine()) != null)
        {
            var f = line.Split('\t');
            if (f.Length < 3) continue;
            string reply;
            try
            {
                switch (f[1])
                {
                    case "thumb": reply = "ok\t" + Media.Thumb(f[2], f[3], int.Parse(f[4])); break;
                    case "photo": reply = "ok\t" + Media.Photo(f[2], f[3], int.Parse(f[4])); break;
                    case "meta": reply = "ok\t" + Media.Meta(f[2]); break;
                    default: reply = "err\tunknown op"; break;
                }
            }
            catch (Exception e) { reply = "err\t" + e.Message.Replace('\t', ' ').Replace('\n', ' ').Replace('\r', ' '); }
            Console.WriteLine(f[0] + "\t" + reply);
            Console.Out.Flush();
        }
    }
}

static class Media
{
    static readonly string[] PhotoExt = { ".jpg", ".jpeg", ".png", ".gif", ".bmp", ".webp", ".tif", ".tiff", ".heic" };

    static bool IsPhoto(string path) { return PhotoExt.Contains(Path.GetExtension(path).ToLowerInvariant()); }

    public static string Thumb(string input, string output, int px)
    {
        Bitmap bmp = null;
        // GDI+ handles common photo formats directly (fast, keeps EXIF); everything else (videos,
        // HEIC, WebP) goes through the Windows Shell, the same thumbnails Explorer shows.
        if (IsPhoto(input) && !input.EndsWith(".heic", StringComparison.OrdinalIgnoreCase) && !input.EndsWith(".webp", StringComparison.OrdinalIgnoreCase))
        {
            try { using (var img = Image.FromFile(input)) { bmp = Fit(img, px, px, Orientation(img)); } } catch { bmp = null; }
        }
        if (bmp == null) bmp = ShellThumb.Get(input, px);
        if (bmp == null) throw new Exception("no thumbnail available");
        using (bmp) SaveJpeg(bmp, output, 82);
        return output;
    }

    public static string Photo(string input, string output, int px)
    {
        using (var img = Image.FromFile(input))
        using (var bmp = Fit(img, px, px, Orientation(img)))
            SaveJpeg(bmp, output, 88);
        return output;
    }

    public static string Meta(string input)
    {
        double duration = 0; int width = 0, height = 0; string taken = null;
        try
        {
            var shell = Activator.CreateInstance(Type.GetTypeFromProgID("Shell.Application"));
            dynamic folder = shell.GetType().InvokeMember("NameSpace", System.Reflection.BindingFlags.InvokeMethod, null, shell, new object[] { Path.GetDirectoryName(input) });
            dynamic item = folder.ParseName(Path.GetFileName(input));
            if (item != null)
            {
                object d = item.ExtendedProperty("System.Media.Duration");          // 100 ns units
                if (d != null) duration = Convert.ToUInt64(d) / 10000000.0;
                object w = item.ExtendedProperty("System.Video.FrameWidth") ?? item.ExtendedProperty("System.Image.HorizontalSize");
                object h = item.ExtendedProperty("System.Video.FrameHeight") ?? item.ExtendedProperty("System.Image.VerticalSize");
                if (w != null) width = Convert.ToInt32(w);
                if (h != null) height = Convert.ToInt32(h);
                object t = item.ExtendedProperty("System.Photo.DateTaken");
                if (t is DateTime) taken = ((DateTime)t).ToUniversalTime().ToString("o");
            }
        }
        catch { }
        return "{\"duration\":" + duration.ToString("0.###", System.Globalization.CultureInfo.InvariantCulture) +
               ",\"width\":" + width + ",\"height\":" + height +
               ",\"taken\":" + (taken == null ? "null" : "\"" + taken + "\"") + "}";
    }

    // EXIF orientation (tag 0x0112) -> rotation to apply.
    static RotateFlipType Orientation(Image img)
    {
        if (!img.PropertyIdList.Contains(0x0112)) return RotateFlipType.RotateNoneFlipNone;
        switch (img.GetPropertyItem(0x0112).Value[0])
        {
            case 3: return RotateFlipType.Rotate180FlipNone;
            case 6: return RotateFlipType.Rotate90FlipNone;
            case 8: return RotateFlipType.Rotate270FlipNone;
            default: return RotateFlipType.RotateNoneFlipNone;
        }
    }

    static Bitmap Fit(Image src, int maxW, int maxH, RotateFlipType rotate)
    {
        bool swap = rotate == RotateFlipType.Rotate90FlipNone || rotate == RotateFlipType.Rotate270FlipNone;
        int sw = swap ? src.Height : src.Width, sh = swap ? src.Width : src.Height;
        double scale = Math.Min(1.0, Math.Min((double)maxW / sw, (double)maxH / sh));
        int w = Math.Max(1, (int)(sw * scale)), h = Math.Max(1, (int)(sh * scale));
        using (var rotated = new Bitmap(src))
        {
            rotated.RotateFlip(rotate);
            var dst = new Bitmap(w, h, PixelFormat.Format24bppRgb);
            using (var g = Graphics.FromImage(dst))
            {
                g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                g.DrawImage(rotated, 0, 0, w, h);
            }
            return dst;
        }
    }

    static void SaveJpeg(Bitmap bmp, string path, long quality)
    {
        var codec = ImageCodecInfo.GetImageEncoders().First(c => c.MimeType == "image/jpeg");
        var ep = new EncoderParameters(1); ep.Param[0] = new EncoderParameter(System.Drawing.Imaging.Encoder.Quality, quality);
        Directory.CreateDirectory(Path.GetDirectoryName(path));
        var tmp = path + ".tmp";
        bmp.Save(tmp, codec, ep);
        if (File.Exists(path)) File.Delete(path);
        File.Move(tmp, path);
    }
}

// Windows Shell thumbnails (IShellItemImageFactory): videos, HEIC, WebP, anything Explorer can preview.
static class ShellThumb
{
    [ComImport, Guid("bcc18b79-ba16-442f-80c4-8a59c30c463b"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IShellItemImageFactory { [PreserveSig] int GetImage(SIZE size, int flags, out IntPtr phbm); }
    [StructLayout(LayoutKind.Sequential)] struct SIZE { public int cx, cy; public SIZE(int x, int y) { cx = x; cy = y; } }
    [DllImport("shell32.dll", CharSet = CharSet.Unicode, PreserveSig = false)]
    static extern void SHCreateItemFromParsingName(string path, IntPtr pbc, [MarshalAs(UnmanagedType.LPStruct)] Guid riid, out IShellItemImageFactory item);
    [DllImport("gdi32.dll")] static extern bool DeleteObject(IntPtr h);

    public static Bitmap Get(string path, int px)
    {
        IShellItemImageFactory f;
        try { SHCreateItemFromParsingName(path, IntPtr.Zero, typeof(IShellItemImageFactory).GUID, out f); } catch { return null; }
        IntPtr hbm;
        const int BIGGERSIZEOK = 0x1, THUMBNAILONLY = 0x8;   // never return a generic file icon
        int hr = f.GetImage(new SIZE(px, px), BIGGERSIZEOK | THUMBNAILONLY, out hbm);
        Marshal.ReleaseComObject(f);
        if (hr != 0 || hbm == IntPtr.Zero) return null;
        try
        {
            using (var raw = Image.FromHbitmap(hbm))
            {
                double scale = Math.Min(1.0, (double)px / Math.Max(raw.Width, raw.Height));
                var dst = new Bitmap(Math.Max(1, (int)(raw.Width * scale)), Math.Max(1, (int)(raw.Height * scale)), PixelFormat.Format24bppRgb);
                using (var g = Graphics.FromImage(dst)) { g.InterpolationMode = InterpolationMode.HighQualityBicubic; g.DrawImage(raw, 0, 0, dst.Width, dst.Height); }
                return dst;
            }
        }
        finally { DeleteObject(hbm); }
    }
}

// The modern Windows open dialog (IFileOpenDialog), for folders or multiple files.
static class Picker
{
    [ComImport, Guid("DC1C5A9C-E88A-4dde-A5A1-60F82A20AEF7")] class FileOpenDialogRCW { }

    [ComImport, Guid("d57c7288-d4ad-4768-be02-9d969532d960"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IFileOpenDialog
    {
        [PreserveSig] int Show(IntPtr parent);
        void SetFileTypes(uint count, [MarshalAs(UnmanagedType.LPArray)] COMDLG_FILTERSPEC[] specs);
        void SetFileTypeIndex(uint index);
        void GetFileTypeIndex(out uint index);
        void Advise(IntPtr events, out uint cookie);
        void Unadvise(uint cookie);
        void SetOptions(uint fos);
        void GetOptions(out uint fos);
        void SetDefaultFolder(IShellItem item);
        void SetFolder(IShellItem item);
        void GetFolder(out IShellItem item);
        void GetCurrentSelection(out IShellItem item);
        void SetFileName([MarshalAs(UnmanagedType.LPWStr)] string name);
        void GetFileName([MarshalAs(UnmanagedType.LPWStr)] out string name);
        void SetTitle([MarshalAs(UnmanagedType.LPWStr)] string title);
        void SetOkButtonLabel([MarshalAs(UnmanagedType.LPWStr)] string text);
        void SetFileNameLabel([MarshalAs(UnmanagedType.LPWStr)] string label);
        void GetResult(out IShellItem item);
        void AddPlace(IShellItem item, int fdap);
        void SetDefaultExtension([MarshalAs(UnmanagedType.LPWStr)] string ext);
        void Close(int hr);
        void SetClientGuid(ref Guid guid);
        void ClearClientData();
        void SetFilter(IntPtr filter);
        void GetResults(out IShellItemArray items);
        void GetSelectedItems(out IShellItemArray items);
    }

    [ComImport, Guid("43826d1e-e718-42ee-bc55-a1e261c37bfe"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IShellItem
    {
        void BindToHandler(IntPtr pbc, ref Guid bhid, ref Guid riid, out IntPtr ppv);
        void GetParent(out IShellItem item);
        void GetDisplayName(uint sigdn, [MarshalAs(UnmanagedType.LPWStr)] out string name);
        void GetAttributes(uint mask, out uint attrs);
        void Compare(IShellItem other, uint hint, out int order);
    }

    [ComImport, Guid("b63ea76d-1f85-456f-a19c-48159efa858b"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IShellItemArray
    {
        void BindToHandler(IntPtr pbc, ref Guid bhid, ref Guid riid, out IntPtr ppv);
        void GetPropertyStore(int flags, ref Guid riid, out IntPtr ppv);
        void GetPropertyDescriptionList(IntPtr keyType, ref Guid riid, out IntPtr ppv);
        void GetAttributes(int attribFlags, uint mask, out uint attrs);
        void GetCount(out uint count);
        void GetItemAt(uint index, out IShellItem item);
        void EnumItems(out IntPtr ppenum);
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct COMDLG_FILTERSPEC { [MarshalAs(UnmanagedType.LPWStr)] public string Name; [MarshalAs(UnmanagedType.LPWStr)] public string Spec; }

    [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll")] static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);

    const uint FOS_PICKFOLDERS = 0x20, FOS_FORCEFILESYSTEM = 0x40, FOS_ALLOWMULTISELECT = 0x200, FOS_PATHMUSTEXIST = 0x800, FOS_FILEMUSTEXIST = 0x1000;
    const uint SIGDN_FILESYSPATH = 0x80058000;

    public static List<string> Pick(bool folders, bool multi)
    {
        var result = new List<string>();
        // A tiny top-most owner window, so the dialog opens in front of the browser/app window.
        using (var owner = new Form { TopMost = true, ShowInTaskbar = false, FormBorderStyle = FormBorderStyle.None, Size = new Size(1, 1), StartPosition = FormStartPosition.CenterScreen, Opacity = 0 })
        {
            owner.Show();
            keybd_event(0x12, 0, 0, UIntPtr.Zero); keybd_event(0x12, 0, 2, UIntPtr.Zero);   // ALT tap: allowed to take focus
            SetForegroundWindow(owner.Handle);
            var dlg = (IFileOpenDialog)new FileOpenDialogRCW();
            try
            {
                uint fos = FOS_FORCEFILESYSTEM | FOS_PATHMUSTEXIST;
                if (folders) fos |= FOS_PICKFOLDERS; else fos |= FOS_FILEMUSTEXIST;
                if (multi) fos |= FOS_ALLOWMULTISELECT;
                dlg.SetOptions(fos);
                dlg.SetTitle(folders ? "Choose a folder to show on the TV" : "Choose videos and photos to show on the TV");
                if (!folders)
                {
                    dlg.SetFileTypes(3, new[] {
                        new COMDLG_FILTERSPEC { Name = "Videos and photos", Spec = "*.mp4;*.mkv;*.avi;*.mov;*.m4v;*.webm;*.ts;*.wmv;*.flv;*.mpg;*.mpeg;*.3gp;*.jpg;*.jpeg;*.png;*.gif;*.bmp;*.webp;*.heic" },
                        new COMDLG_FILTERSPEC { Name = "Videos", Spec = "*.mp4;*.mkv;*.avi;*.mov;*.m4v;*.webm;*.ts;*.wmv;*.flv;*.mpg;*.mpeg;*.3gp" },
                        new COMDLG_FILTERSPEC { Name = "Photos", Spec = "*.jpg;*.jpeg;*.png;*.gif;*.bmp;*.webp;*.heic" } });
                }
                if (dlg.Show(owner.Handle) != 0) return result;   // cancelled
                IShellItemArray items; dlg.GetResults(out items);
                uint count; items.GetCount(out count);
                for (uint i = 0; i < count; i++)
                {
                    IShellItem item; items.GetItemAt(i, out item);
                    string path; item.GetDisplayName(SIGDN_FILESYSPATH, out path);
                    if (!string.IsNullOrEmpty(path)) result.Add(path);
                }
            }
            finally { Marshal.ReleaseComObject(dlg); }
        }
        return result;
    }
}
