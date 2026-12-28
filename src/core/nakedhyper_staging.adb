------------------------------------------------------------------------------
--  NakedHyper_Staging — Body (SPARK_Mode => On, Zero Heap, Fail-Closed)    --
------------------------------------------------------------------------------
pragma SPARK_Mode (On);

package body NakedHyper_Staging is

   function Read_U16_LE (B : Byte_Array; Off : Positive) return Unsigned_16 is
     (Unsigned_16 (B (Off)) or Shift_Left (Unsigned_16 (B (Off + 1)), 8))
     with Pre => Off >= B'First and then Off < B'Last;

   function Read_U64_LE (B : Byte_Array; Off : Positive) return Unsigned_64
     with Pre => Off >= B'First and then Off <= B'Last and then B'Last - Off >= 7
   is
      Res : Unsigned_64 := 0;
   begin
      for I in reverse 0 .. 7 loop
         Res := Shift_Left (Res, 8) or Unsigned_64 (B (Off + I));
      end loop;
      return Res;
   end Read_U64_LE;

   procedure Zeroize_Stage_Data (S : in out Staging_Buffer) is
   begin
      for I in Stage_Index loop
         S.Data (I) := 0;
      end loop;
   end Zeroize_Stage_Data;

   procedure Init_Staging (S : out Staging_Buffer) is
   begin
      S := (State           => Stage_Idle,
            Target_Cell     => 1,
            Total_Len       => 0,
            Received_Len    => 0,
            Expected_Seq    => 0,
            Expected_SHA256 => (others => 0),
            Verified_Entry  => 0,
            Data            => (others => 0));
   end Init_Staging;

   procedure Abort_Stage (S : in out Staging_Buffer) is
   begin
      Zeroize_Stage_Data (S);
      S.State           := Stage_Idle;
      S.Total_Len       := 0;
      S.Received_Len    := 0;
      S.Expected_Seq    := 0;
      S.Expected_SHA256 := (others => 0);
      S.Verified_Entry  := 0;
   end Abort_Stage;

   procedure Begin_Stage
     (S               : in out Staging_Buffer;
      Target_Cell     : Cell_ID;
      Total_Len       : Natural;
      Expected_SHA256 : Bytes_32;
      Build_Seq       : Unsigned_64;
      Status          : out Status_Code)
   is
   begin
      if Total_Len = 0 or else Total_Len > Max_Stage_Bytes or else Build_Seq = 0 then
         Status := Status_Invalid_State;
         return;
      end if;

      Abort_Stage (S);
      S.State           := Stage_Receiving;
      S.Target_Cell     := Target_Cell;
      S.Total_Len       := Total_Len;
      S.Received_Len    := 0;
      S.Expected_Seq    := Build_Seq;
      S.Expected_SHA256 := Expected_SHA256;
      Status            := Status_OK;
   end Begin_Stage;

   procedure Write_Stage_Chunk
     (S      : in out Staging_Buffer;
      Offset : Natural;
      Chunk  : Byte_Array;
      Status : out Status_Code)
   is
   begin
      if S.State /= Stage_Receiving then
         Status := Status_Invalid_State;
         return;
      end if;
      if Chunk'Length = 0 or else Chunk'Length > Max_Chunk_Bytes then
         Status := Status_Invalid_State;
         return;
      end if;
      if Offset > S.Total_Len or else Chunk'Length > S.Total_Len - Offset then
         Status := Status_Out_Of_Capacity;
         return;
      end if;

      for I in 0 .. Chunk'Length - 1 loop
         S.Data (Offset + 1 + I) := Chunk (Chunk'First + I);
      end loop;

      if Offset + Chunk'Length > S.Received_Len then
         S.Received_Len := Offset + Chunk'Length;
      end if;
      Status := Status_OK;
   end Write_Stage_Chunk;

   procedure Validate_ELF64_Header
     (Image    : Byte_Array;
      Target   : Target_Arch;
      Entry_PA : out Unsigned_64;
      Status   : out Status_Code)
   is
      E_Type    : Unsigned_16;
      E_Machine : Unsigned_16;
      Want_Mach : constant Unsigned_16 :=
        (if Target = Arch_X86_64_SVM then EM_X86_64 else EM_AARCH64);
      F         : Positive;
   begin
      Entry_PA := 0;
      Status   := Status_Manifest_Invalid;

      if Image'Length < ELF64_Min_Hdr_Len or else Image'First > Positive'Last - ELF64_Min_Hdr_Len then
         return;
      end if;
      F := Image'First;

      --  Magic: 0x7F 'E' 'L' 'F', Class: 2 (64-bit), Data: 1 (little-endian)
      if Image (F) /= 16#7F#
        or else Image (F + 1) /= Character'Pos ('E')
        or else Image (F + 2) /= Character'Pos ('L')
        or else Image (F + 3) /= Character'Pos ('F')
        or else Image (F + 4) /= 2
        or else Image (F + 5) /= 1
      then
         return;
      end if;

      E_Type    := Read_U16_LE (Image, F + 16);
      E_Machine := Read_U16_LE (Image, F + 18);
      if (E_Type /= ET_EXEC and then E_Type /= ET_DYN) or else E_Machine /= Want_Mach then
         return;
      end if;

      Entry_PA := Read_U64_LE (Image, F + 24);
      if Entry_PA = 0 then
         return;
      end if;

      Status := Status_OK;
   end Validate_ELF64_Header;

   procedure Parse_ELF64_First_PT_Load
     (Image    : Byte_Array;
      File_Off : out Natural;
      File_Sz  : out Natural;
      Vaddr    : out Unsigned_64;
      Status   : out Status_Code)
   is
      F      : Positive;
      Ph_Off : Unsigned_64;
      Ph_Ent : Unsigned_16;
      Ph_Num : Unsigned_16;
   begin
      File_Off := 0;
      File_Sz  := 0;
      Vaddr    := 0;
      Status   := Status_Manifest_Invalid;

      if Image'Length < ELF64_Min_Hdr_Len or else Image'First > Positive'Last - ELF64_Min_Hdr_Len then
         return;
      end if;
      F := Image'First;

      Ph_Off := Read_U64_LE (Image, F + 32);
      Ph_Ent := Read_U16_LE (Image, F + 54);
      Ph_Num := Read_U16_LE (Image, F + 56);
      if Ph_Ent < 56 or else Ph_Num = 0 or else Ph_Num > 32 then
         return;
      end if;

      for I in 0 .. Natural (Ph_Num) - 1 loop
         declare
            Base : constant Unsigned_64 := Ph_Off + Unsigned_64 (I) * Unsigned_64 (Ph_Ent);
         begin
            exit when Base > Unsigned_64 (Image'Length)
              or else Unsigned_64 (Image'Length) - Base < 56;
            declare
               P_Pos  : constant Positive    := F + Natural (Base);
               P_Type : constant Unsigned_32 :=
                 Unsigned_32 (Read_U16_LE (Image, P_Pos))
                 or Shift_Left (Unsigned_32 (Read_U16_LE (Image, P_Pos + 2)), 16);
               P_Off  : constant Unsigned_64 := Read_U64_LE (Image, P_Pos + 8);
               P_Va   : constant Unsigned_64 := Read_U64_LE (Image, P_Pos + 16);
               P_Fsz  : constant Unsigned_64 := Read_U64_LE (Image, P_Pos + 32);
            begin
               if P_Type = 1 --  PT_LOAD
                 and then P_Fsz <= Unsigned_64 (Image'Length)
                 and then P_Off <= Unsigned_64 (Image'Length) - P_Fsz
               then
                  File_Off := Natural (P_Off);
                  File_Sz  := Natural (P_Fsz);
                  Vaddr    := P_Va;
                  Status   := Status_OK;
                  return;
               end if;
            end;
         end;
      end loop;
   end Parse_ELF64_First_PT_Load;

   procedure Verify_And_Validate_Stage
     (S             : in out Staging_Buffer;
      Provider_PK   : Bytes_32;
      Installed_Seq : Unsigned_64;
      Manifest      : Cell_Manifest_Bytes;
      Target        : Target_Arch;
      Entry_PA_Out  : out Unsigned_64;
      Verified_Seq  : out Unsigned_64;
      Actual_SHA    : out Bytes_32;
      Status        : out Status_Code)
   is
      Entry_PA : Unsigned_64;
      Seq_Out  : Unsigned_64;
      Sha_Out  : Bytes_32;
      St       : Status_Code;
   begin
      Entry_PA_Out := 0;
      Verified_Seq := 0;
      Actual_SHA   := (others => 0);

      if S.State /= Stage_Receiving or else S.Received_Len /= S.Total_Len or else S.Total_Len = 0 then
         Abort_Stage (S);
         Status := Status_Invalid_State;
         return;
      end if;

      --  1. Real SHA-256 over staged image bytes
      Compute_SHA256 (S.Data (1 .. S.Total_Len), Sha_Out);
      if not Constant_Time_Eq_32 (Sha_Out, S.Expected_SHA256) then
         Abort_Stage (S);
         Status := Status_Manifest_Invalid;
         return;
      end if;

      --  2. Real Ed25519 signature + anti-rollback manifest verification
      Verify_Signed_Cell_Manifest
        (Provider_PK   => Provider_PK,
         Expected_Cell => S.Target_Cell,
         Installed_Seq => Installed_Seq,
         Actual_SHA256 => Sha_Out,
         Manifest      => Manifest,
         Verified_Seq  => Seq_Out,
         Status        => St);
      if St /= Status_OK or else Seq_Out /= S.Expected_Seq then
         Abort_Stage (S);
         Status := (if St = Status_OK then Status_Manifest_Invalid else St);
         return;
      end if;

      --  3. Real ELF64 guest ABI & architecture validation
      Validate_ELF64_Header (S.Data (1 .. S.Total_Len), Target, Entry_PA, St);
      if St /= Status_OK then
         Abort_Stage (S);
         Status := St;
         return;
      end if;

      S.Verified_Entry := Entry_PA;
      S.State          := Stage_Verified;
      Entry_PA_Out     := Entry_PA;
      Verified_Seq     := Seq_Out;
      Actual_SHA       := Sha_Out;
      Status           := Status_OK;
   end Verify_And_Validate_Stage;

end NakedHyper_Staging;
