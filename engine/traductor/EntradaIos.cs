// Entrada exportada del traductor de shaders en iOS: el mismo
// dmsh_xlate_main(argc, argv, log) que libdmsh_xlate.so exporta en
// Android (packer/dmsh_xlate_android/Entry.cs del original), para
// que el backend del constructor lo llame igual en las dos
// plataformas. argv como el ejecutable de escritorio (argv[0] =
// archivo de trabajo JSON, argv[1] = carpeta de salida); lo que el
// ejecutable imprime va al archivo log (NULL: a ninguna parte).
// Varios hilos pueden llamarlo a la vez: cada llamada escribe en su
// log. Devuelve el código de salida de Main; una excepción que
// escape devuelve 70.
//
// Diferencia con Android: no hay Sha256.cs. En bionic .NET buscaba
// OpenSSL para SHA256 y Android no lo trae; en Apple usa
// CommonCrypto y la implementación del framework basta.
using System;
using System.Diagnostics.CodeAnalysis;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Text;

static unsafe class DmshXlateEntradaIos
{
    sealed class PorHilo : TextWriter
    {
        [ThreadStatic] public static TextWriter Actual;
        public override Encoding Encoding => Encoding.UTF8;
        public override void Write(char c) => Actual?.Write(c);
        public override void Write(string s) => Actual?.Write(s);
        public override void WriteLine(string s) => Actual?.WriteLine(s);
    }

    static readonly Func<string[], int> Main =
        (Func<string[], int>)typeof(SwshXlate)
            .GetMethod("Main", BindingFlags.Static | BindingFlags.NonPublic)
            .CreateDelegate(typeof(Func<string[], int>));
    static readonly object UnaVez = new();
    static bool _puesto;

    // Main es privado y solo se alcanza por reflexión: en Android el
    // csproj es Exe y Main es raíz del trimmer, pero aquí es Library
    // desde el principio. DynamicDependency lo enraíza explícitamente
    // en vez de depender de que ILLink reconozca el GetMethod.
    [DynamicDependency("Main", typeof(SwshXlate))]
    [UnmanagedCallersOnly(EntryPoint = "dmsh_xlate_main")]
    static int Ejecutar(int argc, byte** argv, byte* log)
    {
        lock (UnaVez)
        {
            if (!_puesto)
            {
                Console.SetOut(new PorHilo());
                Console.SetError(new PorHilo());
                _puesto = true;
            }
        }
        var args = new string[argc];
        for (int i = 0; i < argc; i++)
            args[i] = Marshal.PtrToStringUTF8((IntPtr)argv[i]);
        try
        {
            PorHilo.Actual = log != null
                ? new StreamWriter(Marshal.PtrToStringUTF8((IntPtr)log), false)
                : null;
            if (args.Length == 1 && args[0] == "--tree-sha")
            {
                using var t = typeof(DmshXlateEntradaIos).Assembly
                    .GetManifestResourceStream("tree");
                PorHilo.Actual?.WriteLine(
                    t == null ? "none" : new StreamReader(t).ReadToEnd().Trim());
                return t == null ? 1 : 0;
            }
            return Main(args);
        }
        catch (Exception e)
        {
            PorHilo.Actual?.WriteLine("[RED] dmsh_xlate: " + e);
            return 70;
        }
        finally
        {
            PorHilo.Actual?.Dispose();
            PorHilo.Actual = null;
        }
    }
}
