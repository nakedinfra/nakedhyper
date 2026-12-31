------------------------------------------------------------------------------
--  NakedHyper_Driver_Cell — Implementation (100% SPARK_Mode => On)         --
------------------------------------------------------------------------------
pragma SPARK_Mode (On);

package body NakedHyper_Driver_Cell is

   procedure Setup_Driver_Cell
     (P           : Partition_Table;
      T           : in out IOMMU_Table;
      B           : in out Bus_Table;
      Driver_Cell : Cell_ID;
      App_Cell    : Cell_ID;
      Dev         : Device_ID;
      HW_Slot_ID  : Unsigned_32;
      RX_Chan     : Channel_ID;
      TX_Chan     : Channel_ID;
      Cfg         : out Driver_Cell_Config;
      Status      : out Status_Code)
   is
      T_Saved : constant IOMMU_Table := T;
      B_Saved : constant Bus_Table   := B;
      St      : Status_Code;
   begin
      Cfg := (others => <>);

      if Driver_Cell = App_Cell or else RX_Chan = TX_Chan then
         Status := Status_Permission_Denied;
         return;
      end if;

      --  Verify caller did not pass conflicting partition state.
      if not Partition_Well_Formed (P) then
         Status := Status_Invalid_State;
         return;
      end if;

      Assign_Device (T, Dev, Driver_Cell, HW_Slot_ID, St);
      if St /= Status_OK then
         T      := T_Saved;
         Status := St;
         return;
      end if;

      Configure_Channel
        (B        => B,
         Ch       => RX_Chan,
         Producer => Driver_Cell,
         Consumer => App_Cell,
         Status   => St);
      if St /= Status_OK then
         T      := T_Saved;
         B      := B_Saved;
         Status := St;
         return;
      end if;

      Configure_Channel
        (B        => B,
         Ch       => TX_Chan,
         Producer => App_Cell,
         Consumer => Driver_Cell,
         Status   => St);
      if St /= Status_OK then
         T      := T_Saved;
         B      := B_Saved;
         Status := St;
         return;
      end if;

      Cfg :=
        (Active      => True,
         Driver_Cell => Driver_Cell,
         App_Cell    => App_Cell,
         Device      => Dev,
         RX_Chan     => RX_Chan,
         TX_Chan     => TX_Chan,
         HW_Slot_ID  => HW_Slot_ID);
      Status := Status_OK;
   end Setup_Driver_Cell;

   function Authorize_Driver_DMA
     (P        : Partition_Table;
      T        : IOMMU_Table;
      Cfg      : Driver_Cell_Config;
      Target_F : Frame_Index;
      Is_Write : Boolean) return Boolean
   is
   begin
      if not Cfg.Active then
         return False;
      end if;
      if not T.Devices (Cfg.Device).Assigned
        or else T.Devices (Cfg.Device).Owner /= Cfg.Driver_Cell
      then
         return False;
      end if;
      if Target_F in Hypervisor_Frame_Index then
         return False;
      end if;
      if P.Frames (Target_F).Kind /= Frame_Cell
        or else P.Frames (Target_F).Owner /= Cfg.Driver_Cell
        or else P.Frames (Target_F).Owner = Cfg.App_Cell
      then
         return False;
      end if;

      return Authorize_DMA_Transfer
        (T            => T,
         P            => P,
         Dev          => Cfg.Device,
         Target_Frame => Target_F,
         Is_Write     => Is_Write);
   end Authorize_Driver_DMA;

   procedure Quiesce_Driver_Cell
     (T   : in out IOMMU_Table;
      Cfg : Driver_Cell_Config)
   is
   begin
      if Cfg.Active then
         Quiesce_Cell_Devices (T, Cfg.Driver_Cell);
      end if;
   end Quiesce_Driver_Cell;

end NakedHyper_Driver_Cell;
