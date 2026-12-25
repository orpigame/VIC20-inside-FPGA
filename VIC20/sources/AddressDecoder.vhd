----------------------------------------------------------------------------------
-- Author: D.LAURENS 
-- 
-- Create Date:    14:20:42 09/12/2026 
-- Design Name: 
-- Module Name:    AddressDecoder - Behavioral 
-- Project Name: 
-- Target Devices: XC7A35T 
-- Tool versions: 
-- Description:
--   CPU address decoder of the VIC-20 memory map.
--   * Selects the byte returned to the CPU on a read: RAM, ROMs, color RAM,
--     VIC registers, VIA 1, VIA 2 and UART. The unused areas (I/O2, rest of
--     I/O3) read $FF.
--   * Generates the common chip select of the two VIAs (active low). Address
--     bits 4 and 5, wired to their CS1 input, select VIA 1 or VIA 2.
--   * Generates the chip select of the UART (active high) at $9C00-$9C03 only.
--     It is not repeated in the rest of the area: some games write by accident
--     above the color RAM when they clear it, mostly in $9800-$99FF.
--   * Generates the write enables of the RAM, the color RAM, the VIC registers
--     and the cartridge area ($A000-$BFFF). They are only active while
--     E = '0', i.e. during the cycle and never on the clock edge where the
--     CPU changes its address.
--   * The cartridge area can only be written when Cart_WE_i = '1' (bit 0 of
--     the register $9C00), to load a cartridge. It is locked after a reset.
--   * Selects the memory seen by the VIC: character ROM when the VIC
--     address bit 13 is '0' (VIC $0000-$1FFF = CPU $8000-$9FFF), RAM
--     otherwise (VIC $2000-$3FFF = CPU $0000-$1FFF).
--   * No_Exp_i = '1' (bit 1 of the register $9C00) hides the expansion RAM,
--     $0400-$0FFF and $2000-$7FFF: they read $FF and are not written. The
--     KERNAL then starts as on an unexpanded VIC-20, screen at $1E00 and color
--     RAM at $9600. Some programs only work this way. It is '0' after a reset.
--   * SIM_NO_EXPANSION (simulation only) does the same thing for ever, so that
--     the KERNAL boots in a shorter time.
--
-- Dependencies: DEFINE.VHD 
--
-- Revision: 
-- Revision 0.01 - File Created
-- Additional Comments: 
--
----------------------------------------------------------------------------------
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;
use work.define.all; 

entity AddressDecoder is
    Generic ( -- Simulation only: hide the expansion RAM ($0400-$0FFF and
              -- $2000-$7FFF read $FF and are not written). The KERNAL then
              -- sees an unexpanded VIC-20: the RAM test is shorter (boot to
              -- READY in ~0.55 s instead of ~2.4 s), screen at $1E00 and
              -- color RAM at $9600. Keep FALSE for synthesis.
              SIM_NO_EXPANSION  : boolean := false
            );
    Port ( E                 : in  STD_LOGIC;
           RW_n              : in  STD_LOGIC;
           Cart_WE_i         : in  STD_LOGIC;    -- 1 = cartridge area unlocked
           No_Exp_i          : in  STD_LOGIC;    -- 1 = expansion RAM hidden
           QColor_i          : in  STD_LOGIC_VECTOR(3 downto 0);
           QHigh_i           : in  STD_LOGIC_VECTOR(7 downto 0);
           Qram_i            : in  STD_LOGIC_VECTOR(7 downto 0);
           VDU_RAM_i         : in  STD_LOGIC_VECTOR(7 downto 0);
           VDU_QHigh_i       : in  STD_LOGIC_VECTOR(7 downto 0);
           VDU_Register_i    : in  STD_LOGIC_VECTOR(7 downto 0);
           VIA1_Q_i          : in  STD_LOGIC_VECTOR(7 downto 0);
           VIA2_Q_i          : in  STD_LOGIC_VECTOR(7 downto 0);
           UART_Q_i          : in  STD_LOGIC_VECTOR(7 downto 0);
           VDU_Address_i     : in  STD_LOGIC_VECTOR(13 downto 0);
           CpuAddress_i      : in  STD_LOGIC_VECTOR(15 downto 0);
           WEColor_o         : out STD_LOGIC;    
           VDU_RW_n_o        : out STD_LOGIC; 
           VIA_Cs_n_o        : out STD_LOGIC; 
           UART_Cs_o         : out STD_LOGIC; -- UART chip select, active high
           WEHigh_o          : out STD_LOGIC; -- Write in $A000-$BFFF, active high
           WEram_o           : out STD_LOGIC_VECTOR(0 downto 0);
           VDU_Q_o           : out STD_LOGIC_VECTOR(7 downto 0);
           data_o            : out STD_LOGIC_VECTOR(7 downto 0)
         );
end AddressDecoder;

architecture Behavioral of AddressDecoder is

-- Write requests, active low (RW_n of the CPU when the area is selected)
signal WE_Ram   : std_logic;
signal WE_High  : std_logic;
signal WE_Color : std_logic;
signal WE_VDU   : std_logic;
-- VIA selection, active low
signal VIA_CS_n : std_logic;

begin

--------------------------------------------------------------------------
--                                                                      --
--                       CPU Address decoder                            --
--                                                                      --                                                                    
--                                                                      --
-- $8000 - $FFFF  --> HighMem (single Block RAM) :                      --
--                    $E000 - $FFFF  Kernal ROM                         --
--                    $C000 - $DFFF  Basic ROM                          --
--                    $A000 - $BFFF  BLK5 cartridge ($FF if empty)      --
--                    $9C04 - $9FFF : I/O 3 (cartridge slot)            --
--                    $9C00 - $9C03 : UART                              --
--                    $9800 - $9BFF : I/O 2 (cartridge slot)            --
--                    $9400 - $97FF : ColorRAM                          --
--                    $9120 - $912F : VIA #2 (keyboard)                 --
--                    $9110 - $911F : VIA #1 (userport)                 --
--                    $9000 - $900F : VDU registers                     --
--                    $8000 - $8FFF  Characters ROM                     --
--                                                                      --
-- $0000 - $7FFF  --> Low memory (RAM). If No_Exp_i = '1', only         --
--                    $0000 - $03FF and $1000 - $1FFF                   --
--                                                                      --
--------------------------------------------------------------------------
process(RW_n, QHigh_i, Qram_i, CpuAddress_i, QColor_i, VDU_Register_i, 
        VIA1_Q_i, VIA2_Q_i, UART_Q_i, No_Exp_i)
variable A : integer range 0 to 15;
variable B : integer range 0 to 3;
begin
  WE_Ram    <= ACTIF;
  WE_High   <= ACTIF;
  WE_Color  <= ACTIF;
  WE_VDU    <= ACTIF;
  VIA_CS_n  <= ACTIF;
  UART_Cs_o <= INACTIF;

  A := to_integer(unsigned(CpuAddress_i(15 downto 12)));
  B := to_integer(unsigned(CpuAddress_i(11 downto 10)));

  case A is
    -- HighMem addressing ($A000 - $FFFF) : BLK5, Basic, Kernal
    -- $A000 - $BFFF : cartridge, written only if it is unlocked (see WEHigh_o)
     when 10 | 11 =>
       data_o  <= QHigh_i;
       WE_High <= RW_n;
       
     -- $C000 - $FFFF : Basic, Kernal, never written
     when 12 to 15 => 
       data_o <= QHigh_i;

    -- $9000 - $900F : VDU registers
    -- $9110 - $911F : VIA #1 (userport)
    -- $9120 - $912F : VIA #2 (keyboard)
    -- $9400 - $97FF : ColorRAM
    -- $9C00 - $9C03 : UART
    --
    when 9        =>
      case B is
        -- $9000 - $900F : VDU registers
        -- $9110 - $911F : VIA #1 (userport)
        -- $9120 - $912F : VIA #2 (keyboard)
        when 0 =>
          -- $9000 - $900F : VDU registers
          if(unsigned(CpuAddress_i(9 downto 4))=0) then
            WE_VDU <= RW_n;
            data_o <= VDU_Register_i;
            
          -- $9110 - $911F : VIA #1 (userport)
          elsif(unsigned(CpuAddress_i(5 downto 4))=1) then
            VIA_CS_n <= INACTIF;
            data_o   <= VIA1_Q_i; 
            
          -- $9120 - $912F : VIA #2 (keyboard)
          elsif(unsigned(CpuAddress_i(5 downto 4))=2) then
            VIA_CS_n <= INACTIF;
            data_o   <= VIA2_Q_i; 
          --
          else
            data_o <= (others => '1');
          end if;
        
        -- $9400 - $97FF : ColorRAM
        when 1 =>
          data_o   <= x"0"&QColor_i;
          WE_Color <= RW_n;
        
        -- $9800 - $9BFF : I/O 2 (cartridge slot)
        when 2 =>
          data_o <= (others => '1'); 
          
        -- $9C00 - $9FFF : I/O 3 (cartridge slot)
        when others => 
          -- $9C00 - $9C03 : UART
          if(unsigned(CpuAddress_i(9 downto 2))=0) then
            UART_Cs_o <= ACTIF;
            data_o    <= UART_Q_i;
          -- $9C04 - $9FFF : nothing
          else
            data_o <= (others => '1');
          end if;
      end case; 

    -- Characters ROM addressing ($8000 - $8FFF)
    when 8       => data_o <= QHigh_i;

    -- RAM addressing ($0000 - $7FFF)
    when others   =>
      -- Expansion RAM hidden ($0400-$0FFF, $2000-$7FFF)
      if (SIM_NO_EXPANSION or No_Exp_i=ACTIF) and (A>=2 or (A=0 and B/=0)) then
        data_o <= (others => '1');
      --
      else
        data_o <= Qram_i;
        WE_Ram <= RW_n;
      end if;
  end case;
end process;

-- Select RAM write
WEram_o <= "1" when(WE_Ram=INACTIF and E=INACTIF) else
           "0";
 
-- Select ram color        
WEColor_o <= ACTIF when(WE_Color=INACTIF and E=INACTIF) else
             INACTIF;
              
-- Write VDU register             
VDU_RW_n_o <= INACTIF when(WE_VDU=INACTIF and E=INACTIF) else
              ACTIF;

-- VDU switch
VDU_Q_o <= VDU_QHigh_i when(VDU_Address_i(13)='0') else
           VDU_RAM_i;
            
-- VIA chip select, common to VIA 1 and VIA 2, active low
VIA_Cs_n_o <= VIA_CS_n;  

-- Write in the cartridge area, only if it is unlocked
WEHigh_o <= ACTIF when(WE_High=INACTIF and E=INACTIF and Cart_WE_i=ACTIF) else
            INACTIF;
    
end Behavioral;

