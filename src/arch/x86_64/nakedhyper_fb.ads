------------------------------------------------------------------------------
--  NakedCore Minimal Multiboot2 UEFI GOP Linear Framebuffer Console          --
--  8x16 Bitmap Font Renderer directly into GOP Linear RGB Framebuffer.     --
--  No heap, no OS, no libc. Gracefully no-ops when no MB2 FB tag exists.   --
--  Caller (NakedCore.Drivers.Serial) serializes access with UART_Lock.     --
------------------------------------------------------------------------------
pragma SPARK_Mode (Off);

package NakedHyper_FB is

   procedure Initialize;

   function Is_Active return Boolean;

   procedure Put_Char (C : Character);

   --  Reserved bottom status/analytics HUD (does not scroll or touch COM1)
   HUD_Row_Count : constant Natural := 5;
   procedure Draw_HUD_Line
     (Line_Idx : Natural;
      Text     : String;
      Accent   : Boolean := False);

end NakedHyper_FB;
