pragma SPARK_Mode (Off);

with Interfaces;               use Interfaces;
with NakedCore.Arch.X86_64.IO; use NakedCore.Arch.X86_64.IO;

package body NakedHyper_FB is

   NC_Boot_Magic : Unsigned_64
     with Import, Convention => C, External_Name => "nc_boot_magic";
   NC_Boot_Info_Addr : Unsigned_64
     with Import, Convention => C, External_Name => "nc_boot_info_addr";

   MB2_Bootloader_Magic : constant Unsigned_64 := 16#36D7_6289#;
   MB2_Tag_Framebuffer  : constant Unsigned_32 := 8;
   MB2_FB_Type_RGB      : constant Unsigned_8  := 1;
   Identity_Map_Limit   : constant Unsigned_64 := 16#1_0000_0000#; -- 4 GiB

   Font_W : constant Natural := 8;
   Font_H : constant Natural := 16;

   --  Margin inside the screen edge for readability on physical monitors
   Margin_X : constant Natural := 8;
   Margin_Y : constant Natural := 8;

   --  Framebuffer state
   FB_Active : Boolean     := False;
   FB_Addr   : Unsigned_64 := 0;
   FB_Pitch  : Natural     := 0;
   FB_Width  : Natural     := 0;
   FB_Height : Natural     := 0;
   FB_Bytes  : Natural     := 4; -- 3 or 4

   Red_Shift   : Natural := 16;
   Green_Shift : Natural := 8;
   Blue_Shift  : Natural := 0;

   FG_Color : Unsigned_32 := 16#00E6_EDF3#;
   BG_Color : Unsigned_32 := 16#000B_1020#;

   Max_Cols : Natural := 0;
   Max_Rows : Natural := 0;
   Cur_Col  : Natural := 0;
   Cur_Row  : Natural := 0;

   type Glyph_Rows is array (0 .. 15) of Unsigned_8;
   type Font_Table is array (32 .. 126) of Glyph_Rows;

   --  Crisp 8x16 ASCII bitmap font (0x20 ' ' .. 0x7E '~'), MSB = leftmost pixel
   Font_8x16 : constant Font_Table :=
     (32 => (16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#,
             16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#), -- ' '
      33 => (16#00#, 16#00#, 16#18#, 16#3C#, 16#3C#, 16#3C#, 16#18#, 16#18#,
             16#18#, 16#00#, 16#18#, 16#18#, 16#00#, 16#00#, 16#00#, 16#00#), -- '!'
      34 => (16#00#, 16#66#, 16#66#, 16#66#, 16#24#, 16#00#, 16#00#, 16#00#,
             16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#), -- '"'
      35 => (16#00#, 16#00#, 16#00#, 16#6C#, 16#6C#, 16#FE#, 16#6C#, 16#6C#,
             16#6C#, 16#FE#, 16#6C#, 16#6C#, 16#00#, 16#00#, 16#00#, 16#00#), -- '#'
      36 => (16#18#, 16#18#, 16#7C#, 16#C6#, 16#C2#, 16#C0#, 16#7C#, 16#06#,
             16#06#, 16#86#, 16#C6#, 16#7C#, 16#18#, 16#18#, 16#00#, 16#00#), -- '$'
      37 => (16#00#, 16#00#, 16#00#, 16#00#, 16#C2#, 16#C6#, 16#0C#, 16#18#,
             16#30#, 16#60#, 16#C6#, 16#86#, 16#00#, 16#00#, 16#00#, 16#00#), -- '%'
      38 => (16#00#, 16#00#, 16#38#, 16#6C#, 16#6C#, 16#38#, 16#76#, 16#DC#,
             16#CC#, 16#CC#, 16#CC#, 16#76#, 16#00#, 16#00#, 16#00#, 16#00#), -- '&'
      39 => (16#00#, 16#30#, 16#30#, 16#30#, 16#60#, 16#00#, 16#00#, 16#00#,
             16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#), -- '''
      40 => (16#00#, 16#00#, 16#0C#, 16#18#, 16#30#, 16#30#, 16#30#, 16#30#,
             16#30#, 16#30#, 16#18#, 16#0C#, 16#00#, 16#00#, 16#00#, 16#00#), -- '('
      41 => (16#00#, 16#00#, 16#30#, 16#18#, 16#0C#, 16#0C#, 16#0C#, 16#0C#,
             16#0C#, 16#0C#, 16#18#, 16#30#, 16#00#, 16#00#, 16#00#, 16#00#), -- ')'
      42 => (16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#66#, 16#3C#, 16#FF#,
             16#3C#, 16#66#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#), -- '*'
      43 => (16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#18#, 16#18#, 16#7E#,
             16#18#, 16#18#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#), -- '+'
      44 => (16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#,
             16#00#, 16#18#, 16#18#, 16#18#, 16#30#, 16#00#, 16#00#, 16#00#), -- ','
      45 => (16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#FE#,
             16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#), -- '-'
      46 => (16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#,
             16#00#, 16#00#, 16#18#, 16#18#, 16#00#, 16#00#, 16#00#, 16#00#), -- '.'
      47 => (16#00#, 16#00#, 16#00#, 16#00#, 16#02#, 16#06#, 16#0C#, 16#18#,
             16#30#, 16#60#, 16#C0#, 16#80#, 16#00#, 16#00#, 16#00#, 16#00#), -- '/'
      48 => (16#00#, 16#00#, 16#7C#, 16#C6#, 16#CE#, 16#DE#, 16#F6#, 16#E6#,
             16#C6#, 16#C6#, 16#C6#, 16#7C#, 16#00#, 16#00#, 16#00#, 16#00#), -- '0'
      49 => (16#00#, 16#00#, 16#18#, 16#38#, 16#78#, 16#18#, 16#18#, 16#18#,
             16#18#, 16#18#, 16#18#, 16#7E#, 16#00#, 16#00#, 16#00#, 16#00#), -- '1'
      50 => (16#00#, 16#00#, 16#7C#, 16#C6#, 16#06#, 16#0C#, 16#18#, 16#30#,
             16#60#, 16#C0#, 16#C6#, 16#FE#, 16#00#, 16#00#, 16#00#, 16#00#), -- '2'
      51 => (16#00#, 16#00#, 16#7C#, 16#C6#, 16#06#, 16#06#, 16#3C#, 16#06#,
             16#06#, 16#06#, 16#C6#, 16#7C#, 16#00#, 16#00#, 16#00#, 16#00#), -- '3'
      52 => (16#00#, 16#00#, 16#0C#, 16#1C#, 16#3C#, 16#6C#, 16#CC#, 16#FE#,
             16#0C#, 16#0C#, 16#0C#, 16#1E#, 16#00#, 16#00#, 16#00#, 16#00#), -- '4'
      53 => (16#00#, 16#00#, 16#FE#, 16#C0#, 16#C0#, 16#C0#, 16#FC#, 16#06#,
             16#06#, 16#06#, 16#C6#, 16#7C#, 16#00#, 16#00#, 16#00#, 16#00#), -- '5'
      54 => (16#00#, 16#00#, 16#38#, 16#60#, 16#C0#, 16#C0#, 16#FC#, 16#C6#,
             16#C6#, 16#C6#, 16#C6#, 16#7C#, 16#00#, 16#00#, 16#00#, 16#00#), -- '6'
      55 => (16#00#, 16#00#, 16#FE#, 16#C6#, 16#06#, 16#06#, 16#0C#, 16#18#,
             16#30#, 16#30#, 16#30#, 16#30#, 16#00#, 16#00#, 16#00#, 16#00#), -- '7'
      56 => (16#00#, 16#00#, 16#7C#, 16#C6#, 16#C6#, 16#C6#, 16#7C#, 16#C6#,
             16#C6#, 16#C6#, 16#C6#, 16#7C#, 16#00#, 16#00#, 16#00#, 16#00#), -- '8'
      57 => (16#00#, 16#00#, 16#7C#, 16#C6#, 16#C6#, 16#C6#, 16#7E#, 16#06#,
             16#06#, 16#06#, 16#0C#, 16#78#, 16#00#, 16#00#, 16#00#, 16#00#), -- '9'
      58 => (16#00#, 16#00#, 16#00#, 16#00#, 16#18#, 16#18#, 16#00#, 16#00#,
             16#00#, 16#18#, 16#18#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#), -- ':'
      59 => (16#00#, 16#00#, 16#00#, 16#00#, 16#18#, 16#18#, 16#00#, 16#00#,
             16#00#, 16#18#, 16#18#, 16#30#, 16#00#, 16#00#, 16#00#, 16#00#), -- ';'
      60 => (16#00#, 16#00#, 16#00#, 16#06#, 16#0C#, 16#18#, 16#30#, 16#60#,
             16#30#, 16#18#, 16#0C#, 16#06#, 16#00#, 16#00#, 16#00#, 16#00#), -- '<'
      61 => (16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#7E#, 16#00#, 16#00#,
             16#7E#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#), -- '='
      62 => (16#00#, 16#00#, 16#00#, 16#60#, 16#30#, 16#18#, 16#0C#, 16#06#,
             16#0C#, 16#18#, 16#30#, 16#60#, 16#00#, 16#00#, 16#00#, 16#00#), -- '>'
      63 => (16#00#, 16#00#, 16#7C#, 16#C6#, 16#C6#, 16#0C#, 16#18#, 16#18#,
             16#18#, 16#00#, 16#18#, 16#18#, 16#00#, 16#00#, 16#00#, 16#00#), -- '?'
      64 => (16#00#, 16#00#, 16#00#, 16#7C#, 16#C6#, 16#C6#, 16#DE#, 16#DE#,
             16#DE#, 16#DC#, 16#C0#, 16#7C#, 16#00#, 16#00#, 16#00#, 16#00#), -- '@'
      65 => (16#00#, 16#00#, 16#10#, 16#38#, 16#6C#, 16#C6#, 16#C6#, 16#FE#,
             16#C6#, 16#C6#, 16#C6#, 16#C6#, 16#00#, 16#00#, 16#00#, 16#00#), -- 'A'
      66 => (16#00#, 16#00#, 16#FC#, 16#66#, 16#66#, 16#66#, 16#7C#, 16#66#,
             16#66#, 16#66#, 16#66#, 16#FC#, 16#00#, 16#00#, 16#00#, 16#00#), -- 'B'
      67 => (16#00#, 16#00#, 16#3C#, 16#66#, 16#C2#, 16#C0#, 16#C0#, 16#C0#,
             16#C0#, 16#C2#, 16#66#, 16#3C#, 16#00#, 16#00#, 16#00#, 16#00#), -- 'C'
      68 => (16#00#, 16#00#, 16#F8#, 16#6C#, 16#66#, 16#66#, 16#66#, 16#66#,
             16#66#, 16#66#, 16#6C#, 16#F8#, 16#00#, 16#00#, 16#00#, 16#00#), -- 'D'
      69 => (16#00#, 16#00#, 16#FE#, 16#66#, 16#62#, 16#68#, 16#78#, 16#68#,
             16#60#, 16#62#, 16#66#, 16#FE#, 16#00#, 16#00#, 16#00#, 16#00#), -- 'E'
      70 => (16#00#, 16#00#, 16#FE#, 16#66#, 16#62#, 16#68#, 16#78#, 16#68#,
             16#60#, 16#60#, 16#60#, 16#F0#, 16#00#, 16#00#, 16#00#, 16#00#), -- 'F'
      71 => (16#00#, 16#00#, 16#3C#, 16#66#, 16#C2#, 16#C0#, 16#C0#, 16#DE#,
             16#C6#, 16#C6#, 16#66#, 16#3A#, 16#00#, 16#00#, 16#00#, 16#00#), -- 'G'
      72 => (16#00#, 16#00#, 16#C6#, 16#C6#, 16#C6#, 16#C6#, 16#FE#, 16#C6#,
             16#C6#, 16#C6#, 16#C6#, 16#C6#, 16#00#, 16#00#, 16#00#, 16#00#), -- 'H'
      73 => (16#00#, 16#00#, 16#3C#, 16#18#, 16#18#, 16#18#, 16#18#, 16#18#,
             16#18#, 16#18#, 16#18#, 16#3C#, 16#00#, 16#00#, 16#00#, 16#00#), -- 'I'
      74 => (16#00#, 16#00#, 16#1E#, 16#0C#, 16#0C#, 16#0C#, 16#0C#, 16#0C#,
             16#CC#, 16#CC#, 16#CC#, 16#78#, 16#00#, 16#00#, 16#00#, 16#00#), -- 'J'
      75 => (16#00#, 16#00#, 16#E6#, 16#66#, 16#66#, 16#6C#, 16#78#, 16#78#,
             16#6C#, 16#66#, 16#66#, 16#E6#, 16#00#, 16#00#, 16#00#, 16#00#), -- 'K'
      76 => (16#00#, 16#00#, 16#F0#, 16#60#, 16#60#, 16#60#, 16#60#, 16#60#,
             16#60#, 16#62#, 16#66#, 16#FE#, 16#00#, 16#00#, 16#00#, 16#00#), -- 'L'
      77 => (16#00#, 16#00#, 16#C6#, 16#EE#, 16#FE#, 16#FE#, 16#D6#, 16#C6#,
             16#C6#, 16#C6#, 16#C6#, 16#C6#, 16#00#, 16#00#, 16#00#, 16#00#), -- 'M'
      78 => (16#00#, 16#00#, 16#C6#, 16#E6#, 16#F6#, 16#FE#, 16#DE#, 16#CE#,
             16#C6#, 16#C6#, 16#C6#, 16#C6#, 16#00#, 16#00#, 16#00#, 16#00#), -- 'N'
      79 => (16#00#, 16#00#, 16#7C#, 16#C6#, 16#C6#, 16#C6#, 16#C6#, 16#C6#,
             16#C6#, 16#C6#, 16#C6#, 16#7C#, 16#00#, 16#00#, 16#00#, 16#00#), -- 'O'
      80 => (16#00#, 16#00#, 16#FC#, 16#66#, 16#66#, 16#66#, 16#7C#, 16#60#,
             16#60#, 16#60#, 16#60#, 16#F0#, 16#00#, 16#00#, 16#00#, 16#00#), -- 'P'
      81 => (16#00#, 16#00#, 16#7C#, 16#C6#, 16#C6#, 16#C6#, 16#C6#, 16#C6#,
             16#C6#, 16#D6#, 16#DE#, 16#7C#, 16#0C#, 16#0E#, 16#00#, 16#00#), -- 'Q'
      82 => (16#00#, 16#00#, 16#FC#, 16#66#, 16#66#, 16#66#, 16#7C#, 16#6C#,
             16#66#, 16#66#, 16#66#, 16#E6#, 16#00#, 16#00#, 16#00#, 16#00#), -- 'R'
      83 => (16#00#, 16#00#, 16#7C#, 16#C6#, 16#C6#, 16#60#, 16#38#, 16#0C#,
             16#06#, 16#C6#, 16#C6#, 16#7C#, 16#00#, 16#00#, 16#00#, 16#00#), -- 'S'
      84 => (16#00#, 16#00#, 16#7E#, 16#7E#, 16#5A#, 16#18#, 16#18#, 16#18#,
             16#18#, 16#18#, 16#18#, 16#3C#, 16#00#, 16#00#, 16#00#, 16#00#), -- 'T'
      85 => (16#00#, 16#00#, 16#C6#, 16#C6#, 16#C6#, 16#C6#, 16#C6#, 16#C6#,
             16#C6#, 16#C6#, 16#C6#, 16#7C#, 16#00#, 16#00#, 16#00#, 16#00#), -- 'U'
      86 => (16#00#, 16#00#, 16#C6#, 16#C6#, 16#C6#, 16#C6#, 16#C6#, 16#C6#,
             16#C6#, 16#6C#, 16#38#, 16#10#, 16#00#, 16#00#, 16#00#, 16#00#), -- 'V'
      87 => (16#00#, 16#00#, 16#C6#, 16#C6#, 16#C6#, 16#C6#, 16#D6#, 16#D6#,
             16#D6#, 16#FE#, 16#EE#, 16#6C#, 16#00#, 16#00#, 16#00#, 16#00#), -- 'W'
      88 => (16#00#, 16#00#, 16#C6#, 16#C6#, 16#6C#, 16#7C#, 16#38#, 16#38#,
             16#7C#, 16#6C#, 16#C6#, 16#C6#, 16#00#, 16#00#, 16#00#, 16#00#), -- 'X'
      89 => (16#00#, 16#00#, 16#66#, 16#66#, 16#66#, 16#66#, 16#3C#, 16#18#,
             16#18#, 16#18#, 16#18#, 16#3C#, 16#00#, 16#00#, 16#00#, 16#00#), -- 'Y'
      90 => (16#00#, 16#00#, 16#FE#, 16#C6#, 16#86#, 16#0C#, 16#18#, 16#30#,
             16#60#, 16#C2#, 16#C6#, 16#FE#, 16#00#, 16#00#, 16#00#, 16#00#), -- 'Z'
      91 => (16#00#, 16#00#, 16#3C#, 16#30#, 16#30#, 16#30#, 16#30#, 16#30#,
             16#30#, 16#30#, 16#30#, 16#3C#, 16#00#, 16#00#, 16#00#, 16#00#), -- '['
      92 => (16#00#, 16#00#, 16#00#, 16#80#, 16#C0#, 16#E0#, 16#70#, 16#38#,
             16#1C#, 16#0E#, 16#06#, 16#02#, 16#00#, 16#00#, 16#00#, 16#00#), -- '\'
      93 => (16#00#, 16#00#, 16#3C#, 16#0C#, 16#0C#, 16#0C#, 16#0C#, 16#0C#,
             16#0C#, 16#0C#, 16#0C#, 16#3C#, 16#00#, 16#00#, 16#00#, 16#00#), -- ']'
      94 => (16#10#, 16#38#, 16#6C#, 16#C6#, 16#00#, 16#00#, 16#00#, 16#00#,
             16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#), -- '^'
      95 => (16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#,
             16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#FF#, 16#00#, 16#00#), -- '_'
      96 => (16#30#, 16#30#, 16#18#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#,
             16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#), -- '`'
      97 => (16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#78#, 16#0C#, 16#7C#,
             16#CC#, 16#CC#, 16#CC#, 16#76#, 16#00#, 16#00#, 16#00#, 16#00#), -- 'a'
      98 => (16#00#, 16#00#, 16#E0#, 16#60#, 16#60#, 16#78#, 16#6C#, 16#66#,
             16#66#, 16#66#, 16#66#, 16#7C#, 16#00#, 16#00#, 16#00#, 16#00#), -- 'b'
      99 => (16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#7C#, 16#C6#, 16#C0#,
             16#C0#, 16#C0#, 16#C6#, 16#7C#, 16#00#, 16#00#, 16#00#, 16#00#), -- 'c'
     100 => (16#00#, 16#00#, 16#1C#, 16#0C#, 16#0C#, 16#3C#, 16#6C#, 16#CC#,
             16#CC#, 16#CC#, 16#CC#, 16#76#, 16#00#, 16#00#, 16#00#, 16#00#), -- 'd'
     101 => (16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#7C#, 16#C6#, 16#FE#,
             16#C0#, 16#C0#, 16#C6#, 16#7C#, 16#00#, 16#00#, 16#00#, 16#00#), -- 'e'
     102 => (16#00#, 16#00#, 16#38#, 16#6C#, 16#64#, 16#60#, 16#F0#, 16#60#,
             16#60#, 16#60#, 16#60#, 16#F0#, 16#00#, 16#00#, 16#00#, 16#00#), -- 'f'
     103 => (16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#76#, 16#CC#, 16#CC#,
             16#CC#, 16#7C#, 16#0C#, 16#CC#, 16#78#, 16#00#, 16#00#, 16#00#), -- 'g'
     104 => (16#00#, 16#00#, 16#E0#, 16#60#, 16#60#, 16#6C#, 16#76#, 16#66#,
             16#66#, 16#66#, 16#66#, 16#E6#, 16#00#, 16#00#, 16#00#, 16#00#), -- 'h'
     105 => (16#00#, 16#00#, 16#18#, 16#18#, 16#00#, 16#38#, 16#18#, 16#18#,
             16#18#, 16#18#, 16#18#, 16#3C#, 16#00#, 16#00#, 16#00#, 16#00#), -- 'i'
     106 => (16#00#, 16#00#, 16#06#, 16#06#, 16#00#, 16#0E#, 16#06#, 16#06#,
             16#06#, 16#06#, 16#66#, 16#66#, 16#3C#, 16#00#, 16#00#, 16#00#), -- 'j'
     107 => (16#00#, 16#00#, 16#E0#, 16#60#, 16#60#, 16#66#, 16#6C#, 16#78#,
             16#78#, 16#6C#, 16#66#, 16#E6#, 16#00#, 16#00#, 16#00#, 16#00#), -- 'k'
     108 => (16#00#, 16#00#, 16#38#, 16#18#, 16#18#, 16#18#, 16#18#, 16#18#,
             16#18#, 16#18#, 16#18#, 16#3C#, 16#00#, 16#00#, 16#00#, 16#00#), -- 'l'
     109 => (16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#EC#, 16#FE#, 16#D6#,
             16#D6#, 16#D6#, 16#C6#, 16#C6#, 16#00#, 16#00#, 16#00#, 16#00#), -- 'm'
     110 => (16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#DC#, 16#66#, 16#66#,
             16#66#, 16#66#, 16#66#, 16#66#, 16#00#, 16#00#, 16#00#, 16#00#), -- 'n'
     111 => (16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#7C#, 16#C6#, 16#C6#,
             16#C6#, 16#C6#, 16#C6#, 16#7C#, 16#00#, 16#00#, 16#00#, 16#00#), -- 'o'
     112 => (16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#DC#, 16#66#, 16#66#,
             16#66#, 16#66#, 16#7C#, 16#60#, 16#60#, 16#F0#, 16#00#, 16#00#), -- 'p'
     113 => (16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#76#, 16#CC#, 16#CC#,
             16#CC#, 16#CC#, 16#7C#, 16#0C#, 16#0C#, 16#1E#, 16#00#, 16#00#), -- 'q'
     114 => (16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#DC#, 16#76#, 16#66#,
             16#60#, 16#60#, 16#60#, 16#F0#, 16#00#, 16#00#, 16#00#, 16#00#), -- 'r'
     115 => (16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#7C#, 16#C6#, 16#60#,
             16#38#, 16#0C#, 16#C6#, 16#7C#, 16#00#, 16#00#, 16#00#, 16#00#), -- 's'
     116 => (16#00#, 16#00#, 16#10#, 16#30#, 16#30#, 16#FC#, 16#30#, 16#30#,
             16#30#, 16#30#, 16#36#, 16#1C#, 16#00#, 16#00#, 16#00#, 16#00#), -- 't'
     117 => (16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#CC#, 16#CC#, 16#CC#,
             16#CC#, 16#CC#, 16#CC#, 16#76#, 16#00#, 16#00#, 16#00#, 16#00#), -- 'u'
     118 => (16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#C3#, 16#C3#, 16#C3#,
             16#C3#, 16#66#, 16#3C#, 16#18#, 16#00#, 16#00#, 16#00#, 16#00#), -- 'v'
     119 => (16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#C6#, 16#C6#, 16#C6#,
             16#D6#, 16#D6#, 16#FE#, 16#6C#, 16#00#, 16#00#, 16#00#, 16#00#), -- 'w'
     120 => (16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#C6#, 16#6C#, 16#38#,
             16#38#, 16#38#, 16#6C#, 16#C6#, 16#00#, 16#00#, 16#00#, 16#00#), -- 'x'
     121 => (16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#C6#, 16#C6#, 16#C6#,
             16#C6#, 16#7E#, 16#06#, 16#0C#, 16#F8#, 16#00#, 16#00#, 16#00#), -- 'y'
     122 => (16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#FE#, 16#CC#, 16#18#,
             16#30#, 16#60#, 16#C6#, 16#FE#, 16#00#, 16#00#, 16#00#, 16#00#), -- 'z'
     123 => (16#00#, 16#00#, 16#0E#, 16#18#, 16#18#, 16#18#, 16#70#, 16#18#,
             16#18#, 16#18#, 16#18#, 16#0E#, 16#00#, 16#00#, 16#00#, 16#00#), -- '{'
     124 => (16#00#, 16#00#, 16#18#, 16#18#, 16#18#, 16#18#, 16#00#, 16#18#,
             16#18#, 16#18#, 16#18#, 16#18#, 16#00#, 16#00#, 16#00#, 16#00#), -- '|'
     125 => (16#00#, 16#00#, 16#70#, 16#18#, 16#18#, 16#18#, 16#0E#, 16#18#,
             16#18#, 16#18#, 16#18#, 16#70#, 16#00#, 16#00#, 16#00#, 16#00#), -- '}'
     126 => (16#00#, 16#00#, 16#76#, 16#DC#, 16#00#, 16#00#, 16#00#, 16#00#,
             16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#)); -- '~'

   function Pack_RGB (R, G, B : Unsigned_8) return Unsigned_32 is
   begin
      return
        Shift_Left (Unsigned_32 (R), Red_Shift)
        or Shift_Left (Unsigned_32 (G), Green_Shift)
        or Shift_Left (Unsigned_32 (B), Blue_Shift);
   end Pack_RGB;

   procedure Write_Pixel (X, Y : Natural; Color : Unsigned_32) is
      Addr : constant Unsigned_64 :=
        FB_Addr + Unsigned_64 (Y) * Unsigned_64 (FB_Pitch)
        + Unsigned_64 (X) * Unsigned_64 (FB_Bytes);
   begin
      if FB_Bytes = 4 then
         Mem_Write_32 (Addr, Color);
      else
         Mem_Write_8 (Addr + 0, Unsigned_8 (Color and 16#FF#));
         Mem_Write_8 (Addr + 1, Unsigned_8 (Shift_Right (Color, 8) and 16#FF#));
         Mem_Write_8 (Addr + 2, Unsigned_8 (Shift_Right (Color, 16) and 16#FF#));
      end if;
   end Write_Pixel;

   procedure Clear_Screen is
      Row_Base : Unsigned_64;
   begin
      for Y in 0 .. FB_Height - 1 loop
         Row_Base := FB_Addr + Unsigned_64 (Y) * Unsigned_64 (FB_Pitch);
         if FB_Bytes = 4 then
            for X in 0 .. FB_Width - 1 loop
               Mem_Write_32 (Row_Base + Unsigned_64 (X) * 4, BG_Color);
            end loop;
         else
            for X in 0 .. FB_Width - 1 loop
               declare
                  Addr : constant Unsigned_64 := Row_Base + Unsigned_64 (X) * 3;
               begin
                  Mem_Write_8 (Addr + 0, Unsigned_8 (BG_Color and 16#FF#));
                  Mem_Write_8 (Addr + 1, Unsigned_8 (Shift_Right (BG_Color, 8) and 16#FF#));
                  Mem_Write_8 (Addr + 2, Unsigned_8 (Shift_Right (BG_Color, 16) and 16#FF#));
               end;
            end loop;
         end if;
      end loop;
   end Clear_Screen;

   procedure Scroll_Up_One_Row is
      Top_Y    : constant Natural := Margin_Y;
      Bottom_Y : constant Natural := Margin_Y + Max_Rows * Font_H;
      Copy_End : constant Natural := Bottom_Y - Font_H;
      Span_Bytes : constant Natural := FB_Width * FB_Bytes;
   begin
      for Y in Top_Y .. Copy_End - 1 loop
         declare
            Dst : constant Unsigned_64 := FB_Addr + Unsigned_64 (Y) * Unsigned_64 (FB_Pitch);
            Src : constant Unsigned_64 := FB_Addr + Unsigned_64 (Y + Font_H) * Unsigned_64 (FB_Pitch);
         begin
            if FB_Bytes = 4 then
               for X in 0 .. FB_Width - 1 loop
                  Mem_Write_32
                    (Dst + Unsigned_64 (X) * 4,
                     Mem_Read_32 (Src + Unsigned_64 (X) * 4));
               end loop;
            else
               for B in 0 .. Span_Bytes - 1 loop
                  Mem_Write_8
                    (Dst + Unsigned_64 (B),
                     Mem_Read_8 (Src + Unsigned_64 (B)));
               end loop;
            end if;
         end;
      end loop;

      for Y in Copy_End .. Bottom_Y - 1 loop
         declare
            Dst : constant Unsigned_64 := FB_Addr + Unsigned_64 (Y) * Unsigned_64 (FB_Pitch);
         begin
            if FB_Bytes = 4 then
               for X in 0 .. FB_Width - 1 loop
                  Mem_Write_32 (Dst + Unsigned_64 (X) * 4, BG_Color);
               end loop;
            else
               for X in 0 .. FB_Width - 1 loop
                  declare
                     Addr : constant Unsigned_64 := Dst + Unsigned_64 (X) * 3;
                  begin
                     Mem_Write_8 (Addr + 0, Unsigned_8 (BG_Color and 16#FF#));
                     Mem_Write_8 (Addr + 1, Unsigned_8 (Shift_Right (BG_Color, 8) and 16#FF#));
                     Mem_Write_8 (Addr + 2, Unsigned_8 (Shift_Right (BG_Color, 16) and 16#FF#));
                  end;
               end loop;
            end if;
         end;
      end loop;
   end Scroll_Up_One_Row;

   procedure Draw_Glyph (Col, Row : Natural; C : Character) is
      Code : Natural := Character'Pos (C);
      Px_X : constant Natural := Margin_X + Col * Font_W;
      Px_Y : constant Natural := Margin_Y + Row * Font_H;
   begin
      if Code < 32 or else Code > 126 then
         Code := Character'Pos ('?');
      end if;

      for GY in 0 .. Font_H - 1 loop
         declare
            Bits : constant Unsigned_8 := Font_8x16 (Code) (GY);
            Row_Addr : constant Unsigned_64 :=
              FB_Addr + Unsigned_64 (Px_Y + GY) * Unsigned_64 (FB_Pitch)
              + Unsigned_64 (Px_X) * Unsigned_64 (FB_Bytes);
         begin
            for GX in 0 .. Font_W - 1 loop
               declare
                  Mask  : constant Unsigned_8 := Shift_Right (16#80#, GX);
                  Color : constant Unsigned_32 :=
                    (if (Bits and Mask) /= 0 then FG_Color else BG_Color);
               begin
                  if FB_Bytes = 4 then
                     Mem_Write_32 (Row_Addr + Unsigned_64 (GX) * 4, Color);
                  else
                     Write_Pixel (Px_X + GX, Px_Y + GY, Color);
                  end if;
               end;
            end loop;
         end;
      end loop;
   end Draw_Glyph;

   procedure New_Line_Internal is
   begin
      Cur_Col := 0;
      if Cur_Row + 1 >= Max_Rows then
         Scroll_Up_One_Row;
         Cur_Row := Max_Rows - 1;
      else
         Cur_Row := Cur_Row + 1;
      end if;
   end New_Line_Internal;

   procedure Initialize is
      Base     : Unsigned_64;
      Total_Sz : Unsigned_32;
      Tag_Off  : Unsigned_64 := 8;
   begin
      FB_Active := False;

      if (NC_Boot_Magic and 16#FFFF_FFFF#) /= MB2_Bootloader_Magic
        or else NC_Boot_Info_Addr < 16#1000#
        or else NC_Boot_Info_Addr >= Identity_Map_Limit - 16#1000#
      then
         return;
      end if;

      Base := NC_Boot_Info_Addr;
      Total_Sz := Mem_Read_32 (Base);
      if Total_Sz < 16 or else Total_Sz > 1_048_576 then
         return;
      end if;

      while Tag_Off + 8 <= Unsigned_64 (Total_Sz) loop
         declare
            Tag_Type : constant Unsigned_32 := Mem_Read_32 (Base + Tag_Off);
            Tag_Size : constant Unsigned_32 := Mem_Read_32 (Base + Tag_Off + 4);
         begin
            exit when Tag_Type = 0 or else Tag_Size < 8;

            if Tag_Type = MB2_Tag_Framebuffer and then Tag_Size >= 32 then
               declare
                  Addr   : constant Unsigned_64 := Mem_Read_64 (Base + Tag_Off + 8);
                  Pitch  : constant Unsigned_32 := Mem_Read_32 (Base + Tag_Off + 16);
                  Width  : constant Unsigned_32 := Mem_Read_32 (Base + Tag_Off + 20);
                  Height : constant Unsigned_32 := Mem_Read_32 (Base + Tag_Off + 24);
                  BPP    : constant Unsigned_8  := Mem_Read_8  (Base + Tag_Off + 28);
                  FType  : constant Unsigned_8  := Mem_Read_8  (Base + Tag_Off + 29);
               begin
                  if FType = MB2_FB_Type_RGB
                    and then (BPP = 32 or else BPP = 24)
                    and then Width >= Unsigned_32 (Margin_X * 2 + Font_W)
                    and then Height >= Unsigned_32 (Margin_Y * 2 + Font_H)
                    and then Addr /= 0
                  then
                     declare
                        B_Per_Px : constant Unsigned_32 := Unsigned_32 (BPP / 8);
                        FB_Span  : constant Unsigned_64 :=
                          Unsigned_64 (Pitch) * Unsigned_64 (Height);
                     begin
                        if Pitch >= Width * B_Per_Px
                          and then FB_Span > 0
                          and then Addr < Identity_Map_Limit
                          and then FB_Span <= Identity_Map_Limit - Addr
                        then
                           FB_Addr   := Addr;
                           FB_Pitch  := Natural (Pitch);
                           FB_Width  := Natural (Width);
                           FB_Height := Natural (Height);
                           FB_Bytes  := Natural (B_Per_Px);

                           if Tag_Size >= 38 then
                              Red_Shift   := Natural (Mem_Read_8 (Base + Tag_Off + 32) and 16#1F#);
                              Green_Shift := Natural (Mem_Read_8 (Base + Tag_Off + 34) and 16#1F#);
                              Blue_Shift  := Natural (Mem_Read_8 (Base + Tag_Off + 36) and 16#1F#);
                           else
                              Red_Shift   := 16;
                              Green_Shift := 8;
                              Blue_Shift  := 0;
                           end if;

                           FG_Color := Pack_RGB (16#E6#, 16#ED#, 16#F3#);
                           BG_Color := Pack_RGB (16#0B#, 16#10#, 16#20#);

                           Max_Cols := (FB_Width - Margin_X * 2) / Font_W;
                           Max_Rows := (FB_Height - Margin_Y * 2) / Font_H;
                           if Max_Rows > HUD_Row_Count + 8 then
                              Max_Rows := Max_Rows - HUD_Row_Count;
                           end if;
                           Cur_Col  := 0;
                           Cur_Row  := 0;

                           if Max_Cols > 0 and then Max_Rows > 0 then
                              FB_Active := True;
                              Clear_Screen;
                           end if;
                           return;
                        end if;
                     end;
                  end if;
               end;
            end if;

            Tag_Off := Tag_Off + ((Unsigned_64 (Tag_Size) + 7) and not 7);
         end;
      end loop;
   end Initialize;

   function Is_Active return Boolean is
   begin
      return FB_Active;
   end Is_Active;

   procedure Put_Char (C : Character) is
   begin
      if not FB_Active then
         return;
      end if;

      if C = ASCII.CR then
         Cur_Col := 0;
      elsif C = ASCII.LF then
         New_Line_Internal;
      elsif C = ASCII.HT then
         declare
            Spaces : constant Natural := 4 - (Cur_Col mod 4);
         begin
            for I in 1 .. Spaces loop
               pragma Unreferenced (I);
               Put_Char (' ');
            end loop;
         end;
      elsif C = ASCII.BS then
         if Cur_Col > 0 then
            Cur_Col := Cur_Col - 1;
            Draw_Glyph (Cur_Col, Cur_Row, ' ');
         end if;
      elsif Character'Pos (C) >= 32 and then Character'Pos (C) <= 126 then
         Draw_Glyph (Cur_Col, Cur_Row, C);
         if Cur_Col + 1 >= Max_Cols then
            New_Line_Internal;
         else
            Cur_Col := Cur_Col + 1;
         end if;
      end if;
   end Put_Char;

   procedure Draw_HUD_Line
     (Line_Idx : Natural;
      Text     : String;
      Accent   : Boolean := False)
   is
      HUD_BG   : constant Unsigned_32 := Pack_RGB (16#0C#, 16#16#, 16#26#);
      HUD_FG   : constant Unsigned_32 := Pack_RGB (16#E6#, 16#F1#, 16#FA#);
      HUD_ACC  : constant Unsigned_32 := Pack_RGB (16#5E#, 16#EA#, 16#A6#);
      FG_Col   : constant Unsigned_32 := (if Accent then HUD_ACC else HUD_FG);
      Draw_Row : constant Natural     := Max_Rows + Line_Idx;
      Px_Y     : constant Natural     := Margin_Y + Draw_Row * Font_H;
   begin
      if not FB_Active or else Line_Idx >= HUD_Row_Count then
         return;
      end if;
      if Px_Y + Font_H > FB_Height then
         return;
      end if;

      for Col in 0 .. Max_Cols - 1 loop
         declare
            Ch   : constant Character :=
              (if Col < Text'Length then Text (Text'First + Col) else ' ');
            Code : Natural := Character'Pos (Ch);
            Px_X : constant Natural := Margin_X + Col * Font_W;
         begin
            if Code < 32 or else Code > 126 then
               Code := Character'Pos (' ');
            end if;
            for GY in 0 .. Font_H - 1 loop
               declare
                  Bits     : constant Unsigned_8 := Font_8x16 (Code) (GY);
                  Row_Addr : constant Unsigned_64 :=
                    FB_Addr + Unsigned_64 (Px_Y + GY) * Unsigned_64 (FB_Pitch)
                    + Unsigned_64 (Px_X) * Unsigned_64 (FB_Bytes);
               begin
                  for GX in 0 .. Font_W - 1 loop
                     declare
                        Mask  : constant Unsigned_8 := Shift_Right (16#80#, GX);
                        Color : constant Unsigned_32 :=
                          (if (Bits and Mask) /= 0 then FG_Col else HUD_BG);
                     begin
                        if FB_Bytes = 4 then
                           Mem_Write_32 (Row_Addr + Unsigned_64 (GX) * 4, Color);
                        else
                           Mem_Write_8 (Row_Addr + Unsigned_64 (GX) * 3 + 0,
                                        Unsigned_8 (Color and 16#FF#));
                           Mem_Write_8 (Row_Addr + Unsigned_64 (GX) * 3 + 1,
                                        Unsigned_8 (Shift_Right (Color, 8) and 16#FF#));
                           Mem_Write_8 (Row_Addr + Unsigned_64 (GX) * 3 + 2,
                                        Unsigned_8 (Shift_Right (Color, 16) and 16#FF#));
                        end if;
                     end;
                  end loop;
               end;
            end loop;
         end;
      end loop;
   end Draw_HUD_Line;

end NakedHyper_FB;
