------------------------------------------------------------------------------
--  NakedHyper_Staging — Verified Chunked Guest Image Staging & ELF64 Loader--
--  SPARK_Mode => On | Zero heap | Bounded static buffer                    --
--                                                                          --
--  Enables incremental upload of signed .naked / ELF64 guest images over   --
--  the management plane, verifying:                                        --
--    1. Complete bounded transfer (no out-of-bounds chunks).               --
--    2. Constant-time SHA-256 match against staged digest.                 --
--    3. Ed25519 108-byte Cell_Manifest signature + monotonic Build_Seq.    --
--    4. Valid ELF64 header (magic, 64-bit LE, ET_EXEC, arch match, entry). --
------------------------------------------------------------------------------
pragma SPARK_Mode (On);

with Interfaces;        use Interfaces;
with NakedHyper_Types;  use NakedHyper_Types;
with NakedHyper_Crypto; use NakedHyper_Crypto;

package NakedHyper_Staging is

   Max_Stage_Bytes : constant := 1_048_576; --  1 MiB static staging slot
   Max_Chunk_Bytes : constant := 256;       --  Fits bounded management frames

   subtype Stage_Index is Positive range 1 .. Max_Stage_Bytes;
   subtype Stage_Len   is Natural  range 0 .. Max_Stage_Bytes;

   ELF64_Min_Hdr_Len : constant := 64;
   EM_X86_64         : constant Unsigned_16 := 62;
   EM_AARCH64        : constant Unsigned_16 := 183;
   ET_EXEC           : constant Unsigned_16 := 2;
   ET_DYN            : constant Unsigned_16 := 3;

   type Stage_State is
     (Stage_Idle,
      Stage_Receiving,
      Stage_Verified);

   type Staging_Buffer is record
      State           : Stage_State := Stage_Idle;
      Target_Cell     : Cell_ID     := 1;
      Total_Len       : Stage_Len   := 0;
      Received_Len    : Stage_Len   := 0;
      Expected_Seq    : Unsigned_64 := 0;
      Expected_SHA256 : Bytes_32    := (others => 0);
      Verified_Entry  : Unsigned_64 := 0;
      Data            : Byte_Array (1 .. Max_Stage_Bytes) := (others => 0);
   end record;

   function Stage_Well_Formed (S : Staging_Buffer) return Boolean is
     (S.Received_Len <= S.Total_Len
      and then (if S.State = Stage_Idle then S.Total_Len = 0 and then S.Received_Len = 0));

   procedure Init_Staging (S : out Staging_Buffer)
     with Global => null,
          Post   => Stage_Well_Formed (S) and then S.State = Stage_Idle;

   procedure Abort_Stage (S : in out Staging_Buffer)
     with Global => null,
          Post   => Stage_Well_Formed (S) and then S.State = Stage_Idle;

   procedure Begin_Stage
     (S               : in out Staging_Buffer;
      Target_Cell     : Cell_ID;
      Total_Len       : Natural;
      Expected_SHA256 : Bytes_32;
      Build_Seq       : Unsigned_64;
      Status          : out Status_Code)
     with Global => null,
          Pre    => Stage_Well_Formed (S),
          Post   => Stage_Well_Formed (S);

   procedure Write_Stage_Chunk
     (S      : in out Staging_Buffer;
      Offset : Natural;
      Chunk  : Byte_Array;
      Status : out Status_Code)
     with Global => null,
          Pre    => Stage_Well_Formed (S),
          Post   => Stage_Well_Formed (S);

   --  Validate ELF64 header & architecture compatibility (no execution!).
   procedure Validate_ELF64_Header
     (Image       : Byte_Array;
      Target      : Target_Arch;
      Entry_PA    : out Unsigned_64;
      Status      : out Status_Code)
     with Global => null;

   --  Extract first PT_LOAD segment descriptor from validated ELF64 image.
   procedure Parse_ELF64_First_PT_Load
     (Image    : Byte_Array;
      File_Off : out Natural;
      File_Sz  : out Natural;
      Vaddr    : out Unsigned_64;
      Status   : out Status_Code)
     with Global => null;

   --  Full fail-closed verification: completeness + SHA-256 + Ed25519 manifest
   --  + anti-rollback + ELF64 ABI validation. Zeroizes staging on failure.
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
     with Global => null,
          Pre    => Stage_Well_Formed (S),
          Post   => Stage_Well_Formed (S)
                    and then (if Status /= Status_OK then
                                 S.State = Stage_Idle and then Entry_PA_Out = 0);

end NakedHyper_Staging;
