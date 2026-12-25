----------------------------------------------------------------------------------
-- Author: Denis Laurens
--
-- Create Date:    14:20:42 20/12/2026
-- Design Name:
-- Module Name:    VIA_R6522 - Behavioral
-- Project Name:   VIC-20
-- Target Devices: XC7A35T
-- Tool versions:
-- Description:
--   6522 VIA (Versatile Interface Adapter) core, used twice in the VIC-20:
--   two 8-bit I/O ports with their data direction registers, CA1 / CB1
--   interrupt inputs with optional latching of the port inputs, CA2 / CB2
--   lines (interrupt inputs, manual, handshake or pulse outputs), timer 1
--   (one-shot or free-run, optional output on PB7), timer 2 (one-shot interval timer or PB6
--   pulse counter), the shift register (serial port on CB1 / CB2, 8 modes) and
--   the IFR / IER interrupt logic driving IRQ_n.
--
--   Clocking: the whole core runs on Phy2, which is the CPU clock (CpuClk,
--   one pulse per CPU cycle). The rising edge of Phy2 is the end of a CPU
--   cycle, i.e. the falling edge of phi2 on the real chip: register writes,
--   read side effects (flag clears) and timer steps all happen on it.
--   Register reads are combinational. The reset (Rst_n) is synchronous.
--
-- Register map (RS):
--   $0 ORB/IRB   $1 ORA/IRA   $2 DDRB    $3 DDRA
--   $4 T1C-L     $5 T1C-H     $6 T1L-L   $7 T1L-H
--   $8 T2C-L     $9 T2C-H     $A SR      $B ACR
--   $C PCR       $D IFR       $E IER     $F ORA/IRA without handshake
--
-- Dependencies: DEFINE.VHD
--
-- Revision:
-- Revision 0.01 - File Created
-- Revision 0.02 - IFR bit 7, IER set/clear, T1C-H reload, T1 one-shot,
--                 register $F, CA1/CB1 flag clear by ORA/ORB access,
--                 IFR updated on the Phy2 edge only, 3-stage CA1/CB1
--                 synchronisers, no latch on the read data
-- Revision 0.03 - Timer 2, interval mode: T2C-H write loads and starts,
--                 IFR5 set once at zero, cleared by T2C-L read / T2C-H write
-- Revision 0.04 - CA2 / CB2: interrupt inputs (IFR0 / IFR3, edge selected
--                 by the PCR, normal or independent clear) and manual
--                 outputs (PCR "110" = low, "111" = high)
-- Revision 0.05 - CA2 / CB2 handshake (PCR "100") and pulse (PCR "101")
--                 output modes
-- Revision 0.06 - Timer 2 pulse counting on PB6 (ACR bit 5 = 1): IFR5 set
--                 on pulse N + 1, when the counter goes past zero
-- Revision 0.07 - Timer 1 output on PB7 (ACR bit 7 = 1, DDRB bit 7 = 1):
--                 one-shot pulse or free-run square wave
-- Revision 0.08 - Shift register, input modes: T2 clock (001), Phy2 clock
--                 (010) and external CB1 clock (011)
-- Revision 0.09 - Shift register, mode 000 and output modes: T2 clock free-run
--                 (100), T2 clock (101), Phy2 clock (110) and external CB1
--                 clock (111). CB2 changes on the CB1 falling edge.
-- Additional Comments:
--
----------------------------------------------------------------------------------
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;
use work.define.all;


entity VIA_R6522 is
	port ( Phy2      : in  std_logic;
           rst_n     : in  std_logic;
           cs1       : in  std_logic;
           cs2_n     : in  std_logic;
           Rw_n      : in  std_logic;
	       CA1       : in  std_logic;
	       CB1       : in  std_logic;
	       CA2_In    : in  std_logic;
	       CB2_In    : in  std_logic;
	       RS        : in  std_logic_vector(3 downto 0);
           Qin       : in  std_logic_vector(7 downto 0);
           PA_In     : in  std_logic_vector(7 downto 0);
           PB_In     : in  std_logic_vector(7 downto 0);
 	       IRQ_n     : out std_logic;
	       CA2_OE    : out std_logic; -- Output CA2 when high bit state
	       CB1_OE    : out std_logic; -- Output CB1 when high bit state
	       CB2_OE    : out std_logic; -- Output CB2 when high bit state
	       CA2_Out   : out std_logic;
	       CB1_Out   : out std_logic;
	       CB2_Out   : out std_logic;
	       PA_Out    : out std_logic_vector(7 downto 0);
	       PA_OE     : out std_logic_vector(7 downto 0); -- Output PAx when high bit state
	       PB_Out    : out std_logic_vector(7 downto 0);
	       PB_OE     : out std_logic_vector(7 downto 0); -- Output PBx when high bit state
	       QOut      : out std_logic_vector(7 downto 0)
	     );

end VIA_R6522;

architecture Behavioral of VIA_R6522 is

signal CS              : std_logic;
signal Wr_Reg          : std_logic;  -- CPU write cycle on the VIA
signal Rd_Reg          : std_logic;  -- CPU read cycle on the VIA
signal IRQ_r           : std_logic;  -- '1' when an enabled flag is set (IFR bit 7)

-- Timer 1
signal Wr_T1CH         : std_logic;  -- CPU write into T1C-H ($5): load and start
signal T1_Timeout      : std_logic;  -- T1 reaches zero and must set IFR6
signal T1_Armed        : std_logic;  -- one-shot mode: IFR6 not set yet since the last T1C-H write
signal T1_Reload       : std_logic;  -- free-run mode: counter is at $FFFF, reload on the next edge
signal PB7             : std_logic;  -- T1 output level, driven on PB7 when ACR bit 7 = 1 and DDRB bit 7 = 1
signal T1L_L           : unsigned(7 downto 0);
signal T1L_H           : unsigned(7 downto 0);
signal T1_Count        : unsigned(15 downto 0);

-- Timer 2
signal Wr_T2CH         : std_logic;  -- CPU write into T2C-H ($9): load and start
signal T2_Timeout      : std_logic;  -- T2 goes past zero and must set IFR5
signal T2_Armed        : std_logic;  -- IFR5 not set yet since the last T2C-H write
signal PB6_Fall        : std_logic;  -- falling edge of PB6: one pulse counted (ACR bit 5 = 1)
signal Sr_PB6          : unsigned(2 downto 0);  -- PB6: 2 synchroniser stages + 1 edge stage
signal T2C_L           : unsigned(7 downto 0);  -- T2 latch, low byte (written at $8)
signal T2_Count        : unsigned(15 downto 0);

-- Interrupt
signal CA1_Edge        : std_logic;             -- active CA1 edge: sets IFR1
signal CB1_Edge        : std_logic;             -- active CB1 edge: sets IFR4
signal CA2_Edge        : std_logic;             -- active CA2 edge: sets IFR0 in the input modes
signal CB2_Edge        : std_logic;             -- active CB2 edge: sets IFR3 in the input modes
signal Sr_CA1          : unsigned(2 downto 0);  -- 2 synchroniser stages + 1 edge stage
signal Sr_CB1          : unsigned(2 downto 0);
signal Sr_CA2          : unsigned(2 downto 0);  -- 2 synchroniser stages + 1 edge stage
signal Sr_CB2          : unsigned(2 downto 0);

-- Handshake and pulse output modes of CA2 / CB2
signal Wr_ORB          : std_logic;  -- CPU write into ORB ($0): triggers CB2
signal RdWr_ORA        : std_logic;  -- CPU read or write of ORA at $1 (not $F): triggers CA2
signal CA2_Hand        : std_logic;  -- '1': CA2 driven low by the handshake / pulse
signal CB2_Hand        : std_logic;  -- '1': CB2 driven low by the handshake / pulse

-- Shift register (SR)
signal SR_Enabling     : std_logic;  -- '1' when ACR(4:2) /= "000"
signal SR_IFR2Event    : std_logic;  -- one-cycle pulse after the 8th bit: sets IFR2
signal Start_SR        : std_logic;  -- SR access: starts 8 shifts (CB1 made by the core)
signal SR_Event        : std_logic;  -- CPU read or write of the SR ($A)
signal SR_T2_Tick      : std_logic;  -- one pulse every N + 2 cycles, N = T2C-L (T2 modes)
signal Cnt_Reached     : std_logic;  -- the bit being shifted is the 8th one
signal Rst_Cnt         : std_logic;  -- SR access: clears the bit counter
signal Onebit          : std_logic;  -- bit shifted into the SR: CB2 (input modes) or bit 7 (output modes)
signal Mode_011        : std_logic;  -- shift in, external CB1 clock
signal Mode_100        : std_logic;  -- shift out, T2 clock, free-running
signal Mode_111        : std_logic;  -- shift out, external CB1 clock
signal Mode_Phy2       : std_logic;  -- Phy2 clock: modes 010 and 110
signal Mode_T2         : std_logic;  -- T2 clock: modes 001, 100 and 101
signal Mode_CB1        : std_logic;  -- external CB1 clock: modes 011 and 111
signal CB2_o           : std_logic;  -- SR output bit, changes on the CB1 falling edge
signal CB1_R_Edge      : std_logic;  -- rising edge of the external CB1 clock: one bit shifted (011, 111)
signal CB1_F_Edge      : std_logic;  -- falling edge of the external CB1 clock: next bit on CB2 (111)
signal CB2_D1          : std_logic;  -- CB2 delayed by 1 and 2 cycles: aligned with Sr_CB1_0
signal CB2_D2          : std_logic;
signal Sr_CB1_0        : unsigned(2 downto 0);  -- CB1: 2 synchroniser stages + 1 edge stage
signal Sr_Cnt          : unsigned(2 downto 0);  -- number of bits shifted, 0 to 7
signal SR_T2_Cnt       : unsigned(8 downto 0);  -- T2 clock divider: counts from N + 1 down to 0

-- Register
signal PA_D1, PA_D2    : std_logic_vector(7 downto 0); -- port inputs delayed like CA1 / CB1
signal PB_D1, PB_D2    : std_logic_vector(7 downto 0);
signal Latch_PA_In     : std_logic_vector(7 downto 0);
signal Latch_PB_In     : std_logic_vector(7 downto 0);
signal ORA             : std_logic_vector(7 downto 0);
signal ORB             : std_logic_vector(7 downto 0);

signal IFR             : unsigned(6 downto 0);
signal DDRA            : unsigned(7 downto 0);
signal DDRB            : unsigned(7 downto 0);
signal ACR             : unsigned(7 downto 0);
signal PCR             : unsigned(7 downto 0);
signal SR              : unsigned(7 downto 0);
signal IER             : unsigned(6 downto 0);  -- bit 7 is not stored: it reads as 1

begin

-- Chip select condition
CS <= ACTIF when(CS1=ACTIF and CS2_n=INACTIF) else
      INACTIF;

-- CPU access strobes, sampled on the Phy2 edge that ends the CPU cycle
Wr_Reg  <= ACTIF when (CS=ACTIF and Rw_n=nACTIF)   else 
           INACTIF;
           
Rd_Reg  <= ACTIF when (CS=ACTIF and Rw_n=nINACTIF) else 
           INACTIF;
           
Wr_T1CH <= ACTIF when (Wr_Reg=ACTIF and RS=x"5")   else 
           INACTIF;
           
Wr_T2CH <= ACTIF when (Wr_Reg=ACTIF and RS=x"9")   else 
           INACTIF;

-- Port accesses that trigger the CA2 / CB2 handshake and pulse modes:
-- CB2 on a write of ORB only, CA2 on a read or a write of ORA at $1
Wr_ORB  <= ACTIF when (Wr_Reg=ACTIF and RS=x"0")   else 
           INACTIF;
         
RdWr_ORA <= ACTIF when(CS=ACTIF and RS=x"1") else
            INACTIF;

-- SR mode enabled when ACR(4:2) /= "000"          
SR_Enabling <= INACTIF when(ACR(4 downto 2)="000") else
               ACTIF; 

------------------------------------------------------------------------
--                                                                    --
--                 Write Register control and I/O                     --
--                                                                    --
-- Registers written by the CPU only. The IFR and the T1 / T2         --
-- counters are also changed by the hardware: they have their own     --
-- process.                                                           --
--                                                                    --
------------------------------------------------------------------------
process(Phy2)
begin
  if rising_edge(Phy2) then
    if(Rst_n=nACTIF) then
      ORA         <= (others=>'0');
      ORB         <= (others=>'0');
      DDRA        <= (others=>'0');
      DDRB        <= (others=>'0');
      ACR         <= (others=>'0');
      PCR         <= (others=>'0');
      IER         <= (others=>'0');
      T2C_L       <= (others=>'1');
      T1L_L       <= (others=>'1');   -- $FFFF: no fast flag toggling before
      T1L_H       <= (others=>'1');   -- the first latch write
    --
    elsif(Wr_Reg=ACTIF) then
      case To_integer(unsigned(RS)) is
        -- ORB Output register B
        when 0    => ORB  <= Qin;
        -- ORA Output register A, with ($1) or without ($F) handshake
        when 1|15 => ORA  <= Qin;
        -- Data Direction Reg. B (DDRB)
        when 2    => DDRB <= unsigned(Qin);
        -- Data Direction Reg. A (DDRA)
        when 3    => DDRA <= unsigned(Qin);
        -- T1C_L / T1L_L : T1 low-order latch
        when 4|6  => T1L_L <= unsigned(Qin);
        -- T1C_H / T1L_H : T1 high-order latch
        -- ($5 also loads and starts the counter, see the TIMER 1 process)
        when 5|7  => T1L_H <= unsigned(Qin);
        -- T2C_L : T2 low-order latch
        when 8    => T2C_L <= unsigned(Qin);
        -- T2C_H : high byte of the counter
        -- ($9 also loads and starts the counter, see the TIMER 2 process)
        when 9    => Null;
        -- SR : written in the shift register process
        when 10   => Null;        
        -- ACR : Auxiliary control register
        when 11   => ACR <= unsigned(Qin);
        -- PCR : Peripheral control register
        when 12   => PCR <= unsigned(Qin);
        -- IER : Interrupt enable register
        -- bit 7 = 1: the bits at 1 are set; bit 7 = 0: the bits at 1 are
        -- cleared; the bits at 0 are left unchanged
        when 14   =>
          if(Qin(7)=ACTIF) then
            IER <= IER or unsigned(Qin(6 downto 0));
          --
          else
            IER <= IER and not unsigned(Qin(6 downto 0));
          end if;
        -- IFR ($D): see the IFR process
        when others => null;
      end case;
    end if;
  end if;
end process;

------------------------------------------------------------------------
--                                                                    --
--                 Interrupt Flag Register (IFR)                      --
--                                                                    --
-- The CPU clears are applied first, then the hardware sets: when     --
-- both happen on the same edge, the new event is not lost.           --
--   bit 6 T1   : cleared by T1C-L read, T1C-H write                  --
--   bit 5 T2   : cleared by T2C-L read, T2C-H write                  --
--   bit 4 CB1  : cleared by ORB read or write ($0)                   --
--   bit 3 CB2  : idem, except in CB2 independent input mode          --
--                (PCR bits 7-5 = "001" / "011")                      --
--   bit 1 CA1  : cleared by ORA read or write at $1 (not at $F)      --
--   bit 0 CA2  : idem, except in CA2 independent input mode          --
--                (PCR bits 3-1 = "001" / "011")                      --
--   any bit    : cleared by writing 1 into it in the IFR ($D)        --
--                                                                    --
------------------------------------------------------------------------
process(Phy2)
variable IFR_v : unsigned(6 downto 0);
begin
  if rising_edge(Phy2) then
    if(Rst_n=nACTIF) then
      IFR <= (others=>'0');
    --
    else
      IFR_v := IFR;

      -- Clears by the CPU accesses
      if(CS=ACTIF) then
        case To_integer(unsigned(RS)) is
          -- ORB read or write
          when 0  =>
            IFR_v(4) := INACTIF;
            -- CB2 independent input modes: PCR(7 downto 5) = "001" or "011"
            if not(PCR(7)=INACTIF and PCR(5)=ACTIF) then
              IFR_v(3) := INACTIF;
            end if;
          -- ORA read or write with handshake
          when 1  =>
            IFR_v(1) := INACTIF;
            -- CA2 independent input modes: PCR(3 downto 1) = "001" or "011"
            if not(PCR(3)=INACTIF and PCR(1)=ACTIF) then
              IFR_v(0) := INACTIF;
            end if;
          -- T1C-L read
          when 4  =>
            if(Rw_n=nINACTIF) then
              IFR_v(6) := INACTIF;
            end if;
          -- T1C-H write
          when 5  =>
            if(Rw_n=nACTIF) then
              IFR_v(6) := INACTIF;
            end if;
           -- T2C-L read
          when 8  =>
            if(Rw_n=nINACTIF) then
              IFR_v(5) := INACTIF;
            end if;
          -- T2C-H write
          when 9  =>
            if(Rw_n=nACTIF) then
              IFR_v(5) := INACTIF;
            end if;
          -- SR read or write
          when 10  => 
            IFR_v(2) := INACTIF;
          -- IFR write: each bit at 1 clears its flag
          when 13 =>
            if(Rw_n=nACTIF) then
              IFR_v := IFR_v and not unsigned(Qin(6 downto 0));
            end if;
          when others => null;
        end case;
      end if;

      -- Sets by the hardware events
      if(T2_Timeout=ACTIF) then
        IFR_v(5) := ACTIF;
      end if;
      
      if(T1_Timeout=ACTIF) then
        IFR_v(6) := ACTIF;
      end if;
      
      if(CA1_Edge=ACTIF) then
        IFR_v(1) := ACTIF;
      end if;
      
      if(CB1_Edge=ACTIF) then
        IFR_v(4) := ACTIF;
      end if;
 
      -- CA2 sets IFR0 in the input modes only (PCR bit 3 = 0)
      if(CA2_Edge=ACTIF and PCR(3)=INACTIF) then
        IFR_v(0) := ACTIF;
      end if;
      
      -- CB2 sets IFR3 in the input modes only (PCR bit 7 = 0)
      if(CB2_Edge=ACTIF and PCR(7)=INACTIF) then
        IFR_v(3) := ACTIF;
      end if;
      
     -- Reset IFR2 interrupt flag
     if(SR_Enabling=INACTIF) then
       IFR_v(2) := INACTIF;
     -- Set Flag
     elsif(SR_IFR2Event=ACTIF) then
       IFR_v(2) := ACTIF;    
     end if;

      IFR <= IFR_v;
    end if;
  end if;
end process;

---------------------------------
--                             --
-- PORT A I/O direction        --
--                             --
---------------------------------
process (ORA, DDRA )
variable count : integer;
begin
  PA_Out <= (others=>'0');
  for count in 0 to 7 loop
    if(DDRA(count)=ACTIF) then
      PA_Out(count) <= ORA(count);
    end if;
  end loop;
end process;

------------------------------------------------------------------------
--                                                                    --
-- PORT B I/O direction                                               --
--                                                                    --
-- Each output bit (DDRB bit = 1) gives the ORB bit. PB7 gives the    --
-- timer 1 output (PB7 signal) instead of ORB bit 7 when ACR bit 7 =  --
-- 1 and DDRB bit 7 = 1. PB_Out gets a value on every path, so no     --
-- latch is inferred.                                                 --
--                                                                    --
------------------------------------------------------------------------
process (ORB, DDRB, ACR, PB7)
variable count : integer;
begin
  PB_Out <= (others=>'0');
  for count in 0 to 7 loop
    if(DDRB(count)=ACTIF) then
      PB_Out(count) <= ORB(count);
    end if;
  end loop;
  
 -- PB7 from TIMER1: ACR bit 7 = 1 and PB7 set as an output
 if(DDRB(7)=ACTIF and ACR(7)=ACTIF) then
   PB_Out(7) <= PB7;
 end if;  
end process;

-- Output enable
PA_OE <= std_logic_vector(DDRA);
PB_OE <= std_logic_vector(DDRB);

------------------------------------------------------------------------
--                                                                    --
-- CA1 / CB1 edge detection and port input latches                    --
--                                                                    --
-- Sr_xx(0), Sr_xx(1): synchroniser; Sr_xx(2): previous value for the --
-- edge detection. The port inputs are delayed by 2 stages (PA_D2,    --
-- PB_D2) so that the latch takes the port value present at the time --
-- of the CA1 / CB1 edge, as the real chip does.                      --
--                                                                    --
------------------------------------------------------------------------
process(Phy2)
begin
  if rising_edge(Phy2) then
    if(Rst_n=nACTIF) then
      -- Start from the current level: no false edge after the reset
      Sr_CA1 <= (others=>CA1);
      Sr_CB1 <= (others=>CB1);
    --
    else
      Sr_CA1 <= Sr_CA1(1 downto 0)&CA1;
      Sr_CB1 <= Sr_CB1(1 downto 0)&CB1;
    end if;

    PA_D1 <= PA_In;
    PA_D2 <= PA_D1;
    PB_D1 <= PB_In;
    PB_D2 <= PB_D1;

    -- CA1
    if(CA1_Edge=ACTIF) then
      if(ACR(0)=ACTIF) then
        Latch_PA_In <= PA_D2;
      end if;
    end if;

    -- CB1
    if(CB1_Edge=ACTIF) then
      if(ACR(1)=ACTIF) then
        Latch_PB_In <= PB_D2;
      end if;
    end if;
  end if;
end process;

-- Active CA1 edge, as selected by PCR bit 0 (1 = rising, 0 = falling)
CA1_Edge <= ACTIF when (Sr_CA1(2 downto 1)="01" and PCR(0)=ACTIF) or
                       (Sr_CA1(2 downto 1)="10" and PCR(0)=INACTIF) else
            INACTIF;

-- Active CB1 edge, as selected by PCR bit 4 (1 = rising, 0 = falling)
CB1_Edge <= ACTIF when (Sr_CB1(2 downto 1)="01" and PCR(4)=ACTIF) or
                       (Sr_CB1(2 downto 1)="10" and PCR(4)=INACTIF) else
            INACTIF;
            
            
------------------------------------------------------------------------
--                                                                    --
-- CA2 / CB2 edge detection (interrupt input modes)                   --
--                                                                    --
-- Sr_xx(0), Sr_xx(1): synchroniser; Sr_xx(2): previous value for the --
-- edge detection. The PCR selects, for CA2 (bits 3-1) and CB2        --
-- (bits 7-5):                                                        --
--   bit 3 / 7 = 0 : input mode, the active edge sets IFR0 / IFR3     --
--   bit 2 / 6     : active edge, 1 = rising, 0 = falling             --
--   bit 1 / 5     : 1 = independent input, the flag is not cleared   --
--                   by the ORA / ORB access (see the IFR process)    --
-- In the output modes (bit 3 / 7 = 1) the pin sets no flag: the     --
-- edge is masked in the IFR process.                                 --
-- There are no port latches on CA2 / CB2.                            --
--                                                                    --
------------------------------------------------------------------------
process(Phy2)
begin
  if rising_edge(Phy2) then
    if(Rst_n=nACTIF) then
      -- Start from the current level: no false edge after the reset
      Sr_CA2 <= (others=>CA2_In);
      Sr_CB2 <= (others=>CB2_In);
    --
    else
      Sr_CA2 <= Sr_CA2(1 downto 0)&CA2_In;
      Sr_CB2 <= Sr_CB2(1 downto 0)&CB2_In;
    end if;
  end if;
end process;

-- Active CA2 edge, as selected by PCR bit 2 (1 = rising, 0 = falling)
-- (used by the IFR process in the input modes only, PCR bit 3 = 0)
CA2_Edge <= ACTIF when (Sr_CA2(2 downto 1)="01" and PCR(2)=ACTIF) or
                       (Sr_CA2(2 downto 1)="10" and PCR(2)=INACTIF) else
            INACTIF;

-- Active CB2 edge, as selected by PCR bit 6 (1 = rising, 0 = falling)
-- (used by the IFR process in the input modes only, PCR bit 7 = 0)
CB2_Edge <= ACTIF when (Sr_CB2(2 downto 1)="01" and PCR(6)=ACTIF) or
                       (Sr_CB2(2 downto 1)="10" and PCR(6)=INACTIF) else
            INACTIF;

------------------------------------------------------------------------
--                                                                    --
-- CA2 / CB2 outputs                                                  --
--                                                                    --
-- Manual output modes: PCR bits 3-2 (CA2) / 7-6 (CB2) = "11", the    --
-- line copies PCR bit 1 (CA2) / bit 5 (CB2): "110" = low,            --
-- "111" = high.                                                      --
-- Handshake ("100") and pulse ("101") modes: the line is low while   --
-- CA2_Hand / CB2_Hand = 1 (see the next process), high otherwise.    --
-- Shift register output modes (ACR bit 4 = 1): CB2 copies CB2_o,     --
-- whatever the PCR.                                                  --
-- The line is driven when PCR bit 3 / 7 = 1. Every path gives a      --
-- value to the variables, so no latch is inferred.                   --
--                                                                    --
------------------------------------------------------------------------
process(PCR, ACR, CA2_Hand, CB2_Hand, CB2_o)
variable CA2 : std_logic;
variable CB2 : std_logic;
begin
  -- CA2 out
  if(PCR(3 downto 2)="11") then
    CA2 := PCR(1);
  -- CA2 Handshake and impulsion
  elsif(CA2_Hand=ACTIF) then
    CA2 := INACTIF;
  --
  else
    CA2 := ACTIF;
  end if;
  
  -- CB2 SR output modes: they have priority over the PCR
  if(ACR(4)=ACTIF) then
    CB2 := CB2_o;
  -- CB2 out
  elsif(PCR(7 downto 6)="11") then
    CB2 := PCR(5);
  -- CB2 Handshake and impulsion
  elsif(CB2_Hand=ACTIF) then
    CB2 := INACTIF;
  --
  else
    CB2 := ACTIF;
  end if;
  
  CA2_Out <= CA2; 
  CB2_Out <= CB2;     
end process;

-- CA2 and CB2 output enable: all the output modes (PCR bit 3 / 7 = 1).
-- When the SR is enabled, ACR bit 4 gives the CB2 direction instead.
CA2_OE <= PCR(3);

CB2_OE <= PCR(7) when(SR_Enabling=INACTIF) else
          ACR(4); 

------------------------------------------------------------------------
--                                                                    --
-- CA2 / CB2 handshake and pulse output modes                         --
--                                                                    --
-- PCR bits 3-2 (CA2) / 7-6 (CB2) = "10"; bit 1 / 5 selects the mode. --
-- CA2 is triggered by a read or a write of ORA at $1 ($F never       --
-- triggers it), CB2 by a write of ORB ($0) only. The access is seen  --
-- on the Phy2 edge that ends the CPU cycle, so the line is low from  --
-- the next cycle on:                                                 --
--   handshake ("100"): low until the active CA1 / CB1 edge           --
--     (CA1_Edge / CB1_Edge, edge selected by PCR bit 0 / bit 4);     --
--   pulse ("101"): low during one Phy2 cycle.                        --
-- An access wins over the clear on the same edge: a second access in --
-- the next cycle (6502 read-modify-write) or an access on the same   --
-- edge as CA1 / CB1 keeps the line low. Outside these two modes,     --
-- CA2_Hand / CB2_Hand are cleared, so no old state is left behind.   --
--                                                                    --
------------------------------------------------------------------------
process(Phy2)
begin
  if rising_edge(Phy2) then
    if(Rst_n=nACTIF) then
      CA2_Hand <= INACTIF;  
      CB2_Hand <= INACTIF; 
    --
    else
      -- CA2: handshake / pulse modes (PCR bits 3-1 = "100" / "101")
      if(PCR(3 downto 2)="10") then
        -- CA2 handshake: back high on the active CA1 edge
        if(PCR(1)=INACTIF and CA1_Edge=ACTIF) then
          CA2_Hand <= INACTIF;
        -- CA2 pulse: back high one cycle after the access
        elsif(PCR(1)=ACTIF) then
          CA2_Hand  <= INACTIF;
        end if;
       
        -- a new access wins over the clear
        if(RdWr_ORA=ACTIF) then
          CA2_Hand <= ACTIF;
        end if;
      --
      else
        CA2_Hand <= INACTIF;
      end if;
      
      -- CB2: handshake / pulse modes (PCR bits 7-5 = "100" / "101")
      if(PCR(7 downto 6)="10") then
        -- CB2 handshake: back high on the active CB1 edge
        if(PCR(5)=INACTIF and CB1_Edge=ACTIF) then
          CB2_Hand <= INACTIF;
        -- CB2 pulse: back high one cycle after the write
        elsif(PCR(5)=ACTIF) then
         CB2_Hand  <= INACTIF;
        end if;
        
        -- a new access wins over the clear
        if(Wr_ORB=ACTIF) then
          CB2_Hand <= ACTIF;
        end if;
      --
      else
        CB2_Hand <= INACTIF;
      end if;
    end if;
  end if;
end process;

----------------------------------------------------------------
--                                                            --
--                 Read Register control and I/O              --
--                                                            --
-- Combinational read data. DUMMY gets a value on every path  --
-- ($FF when the VIA is not read), so no latch is inferred.   --
--                                                            --
----------------------------------------------------------------
process(Rd_Reg, RS, ORB, DDRA, DDRB, ACR, PCR, IFR, IER, Latch_PA_In,
        Latch_PB_In, PB_In, PA_In, T1_Count, T1L_L, T1L_H, IRQ_r, T2_Count,
        SR)
variable DUMMY : unsigned(7 downto 0);
variable count : integer;
begin
  DUMMY := (others=>'1');

  -- Cs goes high and Rw_n goes high
  if(Rd_Reg=ACTIF) then
    case To_integer(unsigned(RS)) is
      -- IRB Input register B: ORB on the output bits, pins (or latch)
      -- on the input bits
      when 0 => DUMMY := unsigned(ORB);
        for count in 0 to 7 loop
          if(DDRB(count)=INACTIF) then
            if(ACR(1)=ACTIF) then
              DUMMY(Count) := Latch_PB_In(Count);
            --
            else
              DUMMY(Count) := PB_In(Count);
            end if;
          end if;
        end loop;
      -- IRA Input register A, with ($1) or without ($F) handshake:
      -- always the pins (or the latch)
      when 1|15 =>
        if(ACR(0)=ACTIF) then
          DUMMY := unsigned(Latch_PA_In);
        --
        else
          DUMMY := unsigned(PA_In);
        end if;
      -- Data Direction Reg. B (DDRB)
      when 2  => DUMMY := DDRB;
      -- Data Direction Reg. A (DDRA)
      when 3  => DUMMY := DDRA;
      -- T1C_L : T1 counter, low byte
      when 4  => DUMMY := T1_Count(7 downto 0);
      -- T1C_H : T1 counter, high byte
      when 5  => DUMMY := T1_Count(15 downto 8);
      -- T1L_L : T1 latch, low byte
      when 6  => DUMMY := T1L_L;
      -- T1L_H : T1 latch, high byte
      when 7  => DUMMY := T1L_H;
      -- T2C_L : T2 counter low byte
      when 8  => DUMMY := T2_Count(7 downto 0);
      -- T2C_H : T2 counter high byte
      when 9  => DUMMY := T2_Count(15 downto 8);
      --  SR : 
      when 10 => DUMMY := SR;
      -- ACR : Auxiliary control register
      when 11 => DUMMY := ACR;
      -- PCR : Peripheral control register
      when 12 => DUMMY := PCR;
      -- IFR : Interrupt Flag register, bit 7 = an enabled flag is set
      when 13 => DUMMY := IRQ_r&IFR(6 downto 0);
      -- IER : Interrupt enable register, bit 7 reads as 1
      when 14 => DUMMY := '1'&IER(6 downto 0);
      when others => null;
    end case;
  end if;
  QOut <= std_logic_vector(DUMMY);
end process;

---------------------------------
--                             --
--      IRQ Management         --
--                             --
---------------------------------
-- IRQ_r = IFR bit 7: at least one flag set and enabled
IRQ_r <= ACTIF when ((IFR and IER) /= 0) else
         INACTIF;

-- IRQ output, active low
IRQ_n <= nACTIF when (IRQ_r=ACTIF) else
         nINACTIF;

------------------------------------------------------------------------
--                                                                    --
--      TIMER 1                                                       --
--                                                                    --
-- The counter decrements on every Phy2 edge, from the reset on, as   --
-- on the real chip. A T1C-H write loads it with (data & latch low),  --
-- arms the one-shot interrupt and drives the PB7 output low.         --
-- At zero (T1_Timeout):                                              --
--   free-run (ACR bit 6 = 1): IFR6 is set at each pass, the counter  --
--     goes to $FFFF then reloads the latch on the next edge, so the  --
--     period is N + 2 cycles (N..0, $FFFF);                          --
--   one-shot (ACR bit 6 = 0): IFR6 is set only once after the T1C-H --
--     write, the counter keeps decrementing ($FFFF, $FFFE...).       --
-- PB7 output (ACR bit 7 = 1, see the PORT B process): the PB7 signal --
-- goes low after the T1C-H write and is inverted on each T1_Timeout: --
--   one-shot: T1_Timeout comes only once, so PB7 goes back high at   --
--     zero and stays high until the next T1C-H write (one low pulse  --
--     of N + 1 Phy2 cycles);                                         --
--   free-run: PB7 is inverted at each pass, square wave with N + 2   --
--     cycles per level.                                              --
-- The latch writes ($6, $7), the T1C-L read and the IFR6 clear have  --
-- no effect on PB7.                                                  --
--                                                                    --
------------------------------------------------------------------------
process(Phy2)
begin
  if rising_edge(Phy2) then
    if(Rst_n=nACTIF) then
      T1_Count  <= x"FFFF";
      T1_Armed  <= INACTIF;
      T1_Reload <= INACTIF;
      PB7       <= INACTIF;
    -- Load and start
    elsif(Wr_T1CH=ACTIF) then
      T1_Count  <= unsigned(Qin)&T1L_L;
      T1_Armed  <= ACTIF;
      T1_Reload <= INACTIF;
      PB7       <= INACTIF;   -- PB7 output low until the time-out
    -- Free-run reload, one cycle after zero
    elsif(T1_Reload=ACTIF) then
      T1_Count  <= T1L_H&T1L_L;
      T1_Reload <= INACTIF;
    --
    else
      T1_Count <= T1_Count - 1;
      if(T1_Count=0) then
        if(ACR(6)=ACTIF) then
          T1_Reload <= ACTIF;
        --
        else
          T1_Armed  <= INACTIF;
        end if;
      end if;
      -- PB7 output: inverted at each time-out (one-shot: only once, so
      -- back high for good; free-run: square wave)
      if(T1_Timeout=ACTIF) then
        PB7 <= not PB7;
      end if;
    end if;
  end if;
end process;

-- T1 reaches zero: set IFR6 (free-run: always; one-shot: once)
T1_Timeout <= ACTIF when (T1_Count=0 and T1_Reload=INACTIF and Wr_T1CH=INACTIF and
                         (ACR(6)=ACTIF or T1_Armed=ACTIF)) else
              INACTIF;
              
              
------------------------------------------------------------------------
--                                                                    --
--      TIMER 2                                                       --
--                                                                    --
-- Always one-shot: T2 never reloads by itself. A T2C-H write loads   --
-- the counter with (data & latch low), clears IFR5 (IFR process) and --
-- arms the interrupt. ACR bit 5 selects what the counter counts:     --
--   0, interval mode: one step on every Phy2 edge, from the reset on --
--     as on the real chip; IRQ seen N + 2 cycles after the write;    --
--   1, pulse counting: one step on each falling edge of PB6          --
--     (PB6_Fall, after a 2-stage synchroniser); IFR5 is set on pulse --
--     N + 1.                                                         --
-- T2_Timeout = the counter is at 0 and steps on this edge, i.e. goes --
-- past zero ($0000 -> $FFFF): IFR5 is set and T2_Armed is cleared on --
-- that same edge, so IFR5 is set only once after the T2C-H write.    --
-- The counter keeps counting ($FFFF, $FFFE...) without setting IFR5  --
-- again until the next T2C-H write.                                  --
-- The VIC-20 KERNAL only uses the interval mode.                     --
--                                                                    --
------------------------------------------------------------------------
process(Phy2)
begin
  if rising_edge(Phy2) then
    -- PB6 synchroniser and edge stage (overridden by the reset below)
    Sr_PB6 <= Sr_PB6(1 downto 0)&PB_In(6);
    if(Rst_n=nACTIF) then
      T2_Count  <= x"FFFF";
      T2_Armed  <= INACTIF;
      Sr_PB6    <= (others=>PB_In(6));   -- no false edge after the reset
    -- Load and start
    elsif(Wr_T2CH=ACTIF) then
      T2_Count  <= unsigned(Qin)&T2C_L;
      T2_Armed  <= ACTIF;
    --
    else
      -- Count: PB6 pulses (ACR bit 5 = 1) or Phy2 cycles (ACR bit 5 = 0)
      if(PB6_Fall=ACTIF and ACR(5)=ACTIF) then
        T2_Count <= T2_Count - 1;
      --
      elsif(ACR(5)=INACTIF) then
        T2_Count <= T2_Count - 1;      
      end if;
      
      -- IFR5 is set once: disarm on the edge that sets it
      if(T2_Timeout=ACTIF) then
        T2_Armed <= INACTIF;
      end if;
    end if;
  end if;
end process;

-- T2 goes past zero: set IFR5 (one-shot: once). The counter is at 0
-- and steps on this edge:
--   interval mode (ACR bit 5 = 0): it steps on every Phy2 edge
--   PB6 mode      (ACR bit 5 = 1): only on a PB6 falling edge; between
--                 two pulses the counter may stay at 0 for many cycles
T2_Timeout <= ACTIF when (T2_Count=0 and Wr_T2CH=INACTIF and T2_Armed=ACTIF and
                         (ACR(5)=INACTIF or PB6_Fall=ACTIF)) else
              INACTIF;
 
-- Falling edge of PB6 (synchronised): one pulse counted
PB6_Fall <= ACTIF when(Sr_PB6(2 downto 1)="10") else
            INACTIF;            

------------------------------------------------------------------------
--                                                                    --
-- Shift register (SR)                                                --
--                                                                    --
-- The register always shifts from bit 0 to bit 7, on the CB1 rising  --
-- edge.                                                              --
--   Input modes : CB2 enters in bit 0, the first bit received ends   --
--                 in bit 7.                                          --
--   Output modes: bit 7 goes out on CB2 at the CB1 falling edge, and --
--                 goes back into bit 0: after 8 bits the register    --
--                 holds its first value again.                       --
--                                                                    --
-- ACR(4:2)  CB2  CB1 clock           Start        After 8 bits       --
--   000     -    none                -            -                  --
--   001     in   output, T2 rate     SR access    stop, IFR2 set     --
--   010     in   output, Phy2 rate   SR access    stop, IFR2 set     --
--   011     in   input, external     none needed  goes on, IFR2 set  --
--   100     out  output, T2 rate     SR access    goes on, no IFR2   --
--   101     out  output, T2 rate     SR access    stop, IFR2 set     --
--   110     out  output, Phy2 rate   SR access    stop, IFR2 set     --
--   111     out  input, external     none needed  goes on, IFR2 set  --
--                                                                    --
-- SR access = CPU read or write of $A; it also clears IFR2 and the   --
-- bit counter: during a transfer, 8 more bits are shifted.           --
-- A write loads the register in all the modes. In mode 000 it is a   --
-- plain read / write register.                                       --
-- T2 rate  : each CB1 level lasts N + 2 cycles, N = T2C-L.           --
-- Phy2 rate: each CB1 level lasts 1 cycle, so 2 cycles per bit.      --
--                                                                    --
-- State 0: idle, wait for the start                                  --
-- State 1: CB1 high, wait for the CB1 falling edge                   --
-- State 2: wait for the CB1 rising edge, then shift one bit          --
-- State 3: 8 bits done, IFR2 event                                   --
--                                                                    --
------------------------------------------------------------------------
process(Phy2)
variable CB1_o     : std_logic;
variable Shift_Reg : unsigned(7 downto 0);
variable State     : integer range 0 to 3;
begin
  if rising_edge(Phy2) then
    if(Rst_n=nACTIF) then
      CB1_o     := ACTIF;
      Shift_Reg := (others=>'0');
      State     := 0;
      Sr_Cnt    <= (others=>'0');
      CB2_o     <= ACTIF;
    --
    else
      case State is
        -- State 0: idle. Ends the IFR2 event, then waits for the start
        when 0 => 
          SR_IFR2Event <= INACTIF;
          if(Start_SR=ACTIF or Mode_CB1=ACTIF) then
            Sr_Cnt <= (others=>'0');
            -- Modes 011 and 111: no SR access needed, wait for the CB1 edges
            if(Mode_CB1=ACTIF) then
              State := 2;
            -- Other modes: the core makes the CB1 clock
            else
              State  := 1;
            end if;
          end if;
        -- State 1: CB1 falling edge, the next bit is put on CB2 (by the device
        -- in the input modes, by the core in the output modes)
        when 1 => 
          -- T2 modes: wait for the end of the period (N + 2 cycles)
          if(Mode_T2=ACTIF) then
            if(SR_T2_Tick=ACTIF) then
              CB1_o := INACTIF;
              State := 2;
            end if;
          -- Phy2 modes: one cycle only
          else
            CB1_o := INACTIF;
            State := 2;
          end if;
        -- State 2: CB1 rising edge, one bit is shifted
        when 2 => 
          -- External CB1 edge, at once (Phy2 modes) or T2 period over
          if(CB1_R_Edge=ACTIF or Mode_Phy2=ACTIF or SR_T2_Tick=ACTIF) then
            -- CB1 back to 1, Onebit enters in bit 0, one more bit counted
            CB1_o     := ACTIF;
            Shift_Reg := Shift_Reg(6 downto 0)&Onebit; 
            Sr_Cnt    <= Sr_Cnt + 1;
            -- 8th bit: end of the byte
            if(Cnt_Reached=ACTIF) then
              State := 3;
            -- Modes 011 and 111: stay here, wait for the next CB1 edge
            elsif(Mode_CB1=ACTIF) then
              Null;
            -- Other modes: next CB1 falling edge
            else
              State := 1;
            end if;
          end if;
        -- State 3: 8 bits done
        when others => 
          -- Mode 100: free-run, no IFR2 and no stop
          if(Mode_100=ACTIF) then
            State        := 1;
          -- IFR2 event, then idle. CB1 stays at 1 when the core makes it.
          -- Modes 011 and 111 leave state 0 at once: the shift goes on.
          else
            SR_IFR2Event <= ACTIF;
            State        := 0;
          end if;
      end case;
      
      -- SR disabled: back to idle, CB1 at 1
      if(SR_Enabling=INACTIF) then
        State := 0;
        CB1_o := ACTIF;
      end if;
      
      -- CPU write into the SR: loads the register in all the modes
      if(Wr_Reg=ACTIF and RS=x"A") then
        Shift_Reg := unsigned(Qin);
      end if;
      
      -- SR access: clears the bit counter
      if(Rst_Cnt=ACTIF) then
        Sr_Cnt <= (others=>'0');
      end if;
    end if;
      SR      <= Shift_Reg;
      CB1_Out <= CB1_o;
      -- Output modes: bit 7 goes out when CB1 falls. CB2 is then stable on the
      -- CB1 rising edge, where the device takes it.
      if(ACR(4)=ACTIF and (CB1_o=INACTIF or CB1_F_Edge=ACTIF)) then
        CB2_o <= Shift_Reg(7); 
      end if;
  end if;
end process;

-- Start of the shifts when the core makes the CB1 clock
Start_SR <= ACTIF when(SR_Event=ACTIF) else
            INACTIF;
 
-- CPU read or write of the SR ($A)
SR_Event <= ACTIF when(CS=ACTIF and RS=x"A") else
            INACTIF;
            
-- Sr_Cnt = 7: the bit being shifted is the 8th one
Cnt_Reached <= ACTIF when(Sr_Cnt=7) else
               INACTIF;
               
-- Bit shifted into the register. Output modes: bit 7 goes back into bit 0.
-- Mode 011: CB2 is delayed like CB1 to stay aligned with the detected edge.
-- Modes 001 and 010: CB1 comes from the core, CB2 is taken directly.
Onebit <= SR(7)  when(ACR(4)=ACTIF)   else   -- output modes: rotation 
          CB2_D2 when(Mode_011=ACTIF) else
          CB2_In;
          
-- Mode "011": shift in, external CB1 clock
Mode_011 <= ACTIF when(ACR(4 downto 2)="011") else
            INACTIF;

-- Mode "100": shift out, T2 clock, free-running
Mode_100 <= ACTIF when(ACR(4 downto 2)="100") else
            INACTIF;

-- Mode "111": shift out, external CB1 clock
Mode_111 <= ACTIF when(ACR(4 downto 2)="111") else
            INACTIF; 

-- Modes "010" and "110": Phy2 clock
Mode_Phy2 <= ACTIF when(ACR(4 downto 2)="010" or ACR(4 downto 2)="110") else
             INACTIF;
             
-- Modes "001", "100" and "101": T2 clock
Mode_T2 <= ACTIF when(ACR(4 downto 2)="001" or ACR(4 downto 2)="100" or ACR(4 downto 2)="101") else
           INACTIF;
              
-- An SR access clears the bit counter: 8 more bits are shifted, even if a
-- transfer was in progress
Rst_Cnt <= ACTIF when(SR_Event=ACTIF) else
           INACTIF;
 
-- Modes "011" and "111": external CB1 clock
Mode_CB1 <= ACTIF when(Mode_011=ACTIF or Mode_111=ACTIF) else
            INACTIF;
------------------------------------------------------------------------
--                                                                    --
-- SR clock from T2 (modes 001, 100 and 101)                          --
--                                                                    --
-- One SR_T2_Tick pulse every N + 2 cycles, N = T2C-L (latch, $8).    --
-- This counter belongs to the SR: it reloads by itself and does not  --
-- use T2_Count. An SR access restarts the period, so the first CB1   --
-- edge comes N + 2 cycles after the access.                          --
--                                                                    --
------------------------------------------------------------------------
process(Phy2)
begin
  if rising_edge(Phy2) then
    if(Rst_n=nACTIF) then
      SR_T2_Cnt <= (others=>'0');
    --
    else
      -- Start or end of a period: reload with N + 1 (N + 2 cycles down to 0)
      if(Start_SR=ACTIF or SR_T2_Tick=ACTIF) then
        SR_T2_Cnt <= resize(T2C_L, 9) + 1;
      --
      else
        SR_T2_Cnt <= SR_T2_Cnt - 1;
      end if;   
    end if;
  end if;
end process;

SR_T2_Tick <= ACTIF when(SR_T2_Cnt=0 and Mode_T2=ACTIF) else
              INACTIF;
            
-----------------------
-- Sampling CB1/CB2  --
-----------------------
-- External clock mode: CB1 and CB2 pass through the same 2 stages
process(Phy2)
begin
  if rising_edge(Phy2) then
    if(Rst_n=nACTIF) then
      Sr_CB1_0 <= (others=>CB1);
    --
    else
      -- CB1: 2 synchroniser stages, then 1 stage for the edge
      Sr_CB1_0 <= Sr_CB1_0(1 downto 0)&CB1;
      -- CB2 delayed by two Phy2 cycles, like CB1
      CB2_D1   <= CB2_In;
      CB2_D2   <= CB2_D1;
    end if;
  end if;
end process;

-- External CB1 rising edge: shifts one bit (modes 011 and 111)
CB1_R_Edge <= ACTIF when (Sr_CB1_0(2 downto 1)="01" and Mode_CB1=ACTIF) else
              INACTIF;

-- External CB1 falling edge: puts the next bit on CB2 (mode 111)
CB1_F_Edge <= ACTIF when (Sr_CB1_0(2 downto 1)="10" and Mode_111=ACTIF) else
              INACTIF;

-- CB1 is driven by the core in the T2 and Phy2 clock modes. It is an input
-- in the external clock modes (011, 111) and when the SR is disabled (000).
CB1_OE <= INACTIF when(ACR(3 downto 2)="11" or SR_Enabling=INACTIF) else
          ACTIF;
          
end Behavioral;

