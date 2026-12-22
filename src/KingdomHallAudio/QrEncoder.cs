// Offline QR Model 2. Version 5-M for links and short Wi-Fi payloads, 9-L for longer ones.
using System;
using System.Collections.Generic;
using System.Text;

namespace KingdomHallAudio
{
    public sealed class QrCode
    {
        private readonly int Size, DataWords, BlockWords, EccWords;
        private QrCode(bool large)
        {
            Size = large ? 53 : 37;
            DataWords = large ? 232 : 86;
            BlockWords = DataWords / 2;
            EccWords = large ? 30 : 24;
        }
        private static string Escape(string value)
        {
            StringBuilder sb = new StringBuilder();
            foreach(char ch in value)
            {
                if (Char.IsControl(ch)) throw new ArgumentException("Control characters are not supported.");
                if ("\\;,:\"".IndexOf(ch) >= 0) sb.Append('\\');
                sb.Append(ch);
            }
            return sb.ToString();
        }
        public static string[] Wifi(string ssid,string password,bool open,bool hidden)
        {
            if (String.IsNullOrEmpty(ssid) || Encoding.UTF8.GetByteCount(ssid)>32)
                throw new ArgumentException("Enter a Wi-Fi name of 1 to 32 bytes.");
            if (!open && (String.IsNullOrEmpty(password) || Encoding.UTF8.GetByteCount(password)<8 || Encoding.UTF8.GetByteCount(password)>63))
                throw new ArgumentException("Enter a WPA personal passphrase of 8 to 63 bytes.");
            return Encode("WIFI:T:"+(open?"nopass":"WPA")+";S:"+Escape(ssid)+";"+
               (open?"":"P:"+Escape(password)+";")+(hidden?"H:true;":"")+";");
        }
        public static string[] Encode(string message)
        {
            if (String.IsNullOrEmpty(message)) throw new ArgumentException("Missing QR content.");
            byte[] bytes = Encoding.UTF8.GetBytes(message);
            if (bytes.Length > 230) throw new ArgumentException("QR content too long.");
            return new QrCode(bytes.Length>84).Build(bytes);
        }
        private string[] Build(byte[] bytes)
        {
            List<int> bits = new List<int>();
            AppendBits(bits, 4, 4); // Byte mode.
            AppendBits(bits, bytes.Length, 8);
            foreach (byte b in bytes) AppendBits(bits, b, 8);
            AppendBits(bits, 0, Math.Min(4, DataWords * 8 - bits.Count));
            while (bits.Count % 8 != 0) bits.Add(0);
            bool alternate = false;
            while (bits.Count < DataWords * 8)
            {
                AppendBits(bits, alternate ? 0x11 : 0xEC, 8);
                alternate = !alternate;
            }
            byte[] data = new byte[DataWords];
            for (int i = 0; i < bits.Count; i++)
                data[i / 8] |= (byte)(bits[i] << (7 - i % 8));

            byte[][] blocks = new byte[2][];
            byte[][] checks = new byte[2][];
            byte[] generator = Generator(EccWords);
            for (int block = 0; block < 2; block++)
            {
                blocks[block] = new byte[BlockWords];
                Array.Copy(data, block * BlockWords, blocks[block], 0, BlockWords);
                checks[block] = Remainder(blocks[block], generator);
            }
            List<byte> words = new List<byte>();
            for (int i = 0; i < BlockWords; i++)
                for (int b = 0; b < 2; b++) words.Add(blocks[b][i]);
            for (int i = 0; i < EccWords; i++)
                for (int b = 0; b < 2; b++) words.Add(checks[b][i]);

            bool[,] modules = new bool[Size, Size];
            bool[,] reserved = new bool[Size, Size];
            for (int i = 0; i < Size; i++)
            {
                Set(modules, reserved, 6, i, i % 2 == 0);
                Set(modules, reserved, i, 6, i % 2 == 0);
            }
            Finder(modules, reserved, 3, 3);
            Finder(modules, reserved, Size - 4, 3);
            Finder(modules, reserved, 3, Size - 4);
            if(Size==37) Alignment(modules,reserved,30,30);
            else
            {
                int[] centers = {6,26,46};
                foreach(int x in centers)
                    foreach(int y in centers)
                        if (!((x==6 && (y==6 || y==46)) || (x==46 && y==6)))
                            Alignment(modules,reserved,x,y);
                int ver = 9;
                for(int i=0;i<12;i++) ver=(ver<<1)^((ver>>11)*0x1F25);
                ver |= 9<<12;
                for(int i=0;i<18;i++)
                {
                    int x=Size-11+i%3, y=i/3;
                    Set(modules,reserved,x,y,GetBit(ver,i));
                    Set(modules,reserved,y,x,GetBit(ver,i));
                }
            }
            Format(modules, reserved, 0);

            int bit = 0;
            for (int right = Size - 1; right >= 1; right -= 2)
            {
                if (right == 6) right = 5;
                bool upward = ((right + 1) & 2) == 0;
                for (int i = 0; i < Size; i++)
                {
                    int y = upward ? Size - 1 - i : i;
                    for (int j = 0; j < 2; j++)
                    {
                        int x = right - j;
                        if (!reserved[x, y])
                        {
                            modules[x, y] = bit < words.Count * 8 && ((words[bit / 8] >> (7 - bit % 8)) & 1) != 0;
                            bit++;
                        }
                    }
                }
            }
            if (bit != words.Count * 8 + (Size==37?7:0)) throw new InvalidOperationException("QR matrix size mismatch.");

            bool[,] best = null;
            int bestPenalty = Int32.MaxValue;
            for (int mask = 0; mask < 8; mask++)
            {
                bool[,] candidate = (bool[,])modules.Clone();
                for (int y = 0; y < Size; y++)
                    for (int x = 0; x < Size; x++)
                        if (!reserved[x, y] && Mask(mask, x, y)) candidate[x, y] = !candidate[x, y];
                Format(candidate, reserved, mask);
                int p = Penalty(candidate);
                if (p < bestPenalty) { bestPenalty = p; best = candidate; }
            }
            string[] rows = new string[Size];
            for (int y = 0; y < Size; y++)
            {
                char[] row = new char[Size];
                for (int x = 0; x < Size; x++) row[x] = best[x, y] ? '1' : '0';
                rows[y] = new String(row);
            }
            return rows;
        }

        private static void AppendBits(List<int> output, int value, int count)
        {
            for (int b = count - 1; b >= 0; b--) output.Add((value >> b) & 1);
        }

        private static byte Multiply(byte a, byte b)
        {
            int x = a, y = b, z = 0;
            while (y != 0)
            {
                if ((y & 1) != 0) z ^= x;
                x <<= 1;
                if ((x & 0x100) != 0) x ^= 0x11D;
                y >>= 1;
            }
            return (byte)z;
        }

        private static byte[] Generator(int degree)
        {
            byte[] p = new byte[] { 1 };
            byte root = 1;
            for (int i = 0; i < degree; i++)
            {
                byte[] next = new byte[p.Length + 1];
                for (int j = 0; j < p.Length; j++)
                {
                    next[j] ^= p[j];
                    next[j + 1] ^= Multiply(p[j], root);
                }
                p = next;
                root = Multiply(root, 2);
            }
            return p;
        }

        private static byte[] Remainder(byte[] data, byte[] generator)
        {
            byte[] work = new byte[data.Length + generator.Length - 1];
            Array.Copy(data, work, data.Length);
            for (int i = 0; i < data.Length; i++)
            {
                byte factor = work[i];
                if (factor == 0) continue;
                for (int j = 0; j < generator.Length; j++)
                    work[i + j] ^= Multiply(generator[j], factor);
            }
            byte[] result = new byte[generator.Length - 1];
            Array.Copy(work, data.Length, result, 0, result.Length);
            return result;
        }

        private void Alignment(bool[,] m,bool[,] r,int x,int y)
        {
            for(int dy=-2;dy<=2;dy++)
                for(int dx=-2;dx<=2;dx++)
                    Set(m,r,x+dx,y+dy,Math.Max(Math.Abs(dx),Math.Abs(dy))!=1);
        }
        private void Set(bool[,] m, bool[,] r, int x, int y, bool value)
        {
            if (x < 0 || y < 0 || x >= Size || y >= Size) return;
            m[x, y] = value; r[x, y] = true;
        }
        private void Finder(bool[,] m, bool[,] r, int cx, int cy)
        {
            for (int dy = -4; dy <= 4; dy++)
                for (int dx = -4; dx <= 4; dx++)
                {
                    int d = Math.Max(Math.Abs(dx), Math.Abs(dy));
                    Set(m, r, cx + dx, cy + dy, d != 2 && d != 4);
                }
        }
        private static bool GetBit(int value, int i) { return ((value >> i) & 1) != 0; }
        private void Format(bool[,] m, bool[,] r, int mask)
        {
            // Level M has format selector 00, followed by the three-bit mask.
            int data = (Size==37?0:8) | mask, rem = data;
            for (int i = 0; i < 10; i++) rem = (rem << 1) ^ ((rem >> 9) * 0x537);
            int bits = ((data << 10) | rem) ^ 0x5412;
            for (int i = 0; i <= 5; i++) Set(m, r, 8, i, GetBit(bits, i));
            Set(m, r, 8, 7, GetBit(bits, 6));
            Set(m, r, 8, 8, GetBit(bits, 7));
            Set(m, r, 7, 8, GetBit(bits, 8));
            for (int i = 9; i < 15; i++) Set(m, r, 14 - i, 8, GetBit(bits, i));
            for (int i = 0; i < 8; i++) Set(m, r, Size - 1 - i, 8, GetBit(bits, i));
            for (int i = 8; i < 15; i++) Set(m, r, 8, Size - 15 + i, GetBit(bits, i));
            Set(m, r, 8, Size - 8, true);
        }
        private static bool Mask(int mask, int x, int y)
        {
            switch (mask)
            {
                case 0: return (x + y) % 2 == 0;
                case 1: return y % 2 == 0;
                case 2: return x % 3 == 0;
                case 3: return (x + y) % 3 == 0;
                case 4: return (y / 2 + x / 3) % 2 == 0;
                case 5: return x * y % 2 + x * y % 3 == 0;
                case 6: return (x * y % 2 + x * y % 3) % 2 == 0;
                default: return ((x + y) % 2 + x * y % 3) % 2 == 0;
            }
        }

        private int Penalty(bool[,] m)
        {
            int score = 0, dark = 0;
            for (int y = 0; y < Size; y++)
                for (int x = 0; x < Size; x++)
                {
                    if (m[x, y]) dark++;
                    if (x + 1 < Size && y + 1 < Size && m[x, y] == m[x + 1, y] &&
                        m[x, y] == m[x, y + 1] && m[x, y] == m[x + 1, y + 1]) score += 3;
                }
            for (int direction = 0; direction < 2; direction++)
                for (int major = 0; major < Size; major++)
                {
                    int run = 0, pattern = 0;
                    bool previous = false;
                    for (int minor = 0; minor < Size; minor++)
                    {
                        bool value = direction == 0 ? m[minor, major] : m[major, minor];
                        if (minor == 0 || value != previous) run = 1;
                        else run++;
                        if (run == 5) score += 3;
                        else if (run > 5) score++;
                        previous = value;
                        pattern = ((pattern << 1) | (value ? 1 : 0)) & 0x7FF;
                        if (minor >= 10 && (pattern == 0x05D || pattern == 0x5D0)) score += 40;
                    }
                }
            score += Math.Abs(dark * 20 - Size * Size * 10) / (Size * Size) * 10;
            return score;
        }
    }
}
