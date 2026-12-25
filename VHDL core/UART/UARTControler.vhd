----------------------------------------------------------------------------------
-- Author: Denis Laurens 
-- 
-- Create Date:    17:16:22 03/25/2015 
-- Design Name: 
-- Module Name:    UARTControler - Behavioral 
-- Project Name: 
-- Target Devices: XC7A15T
-- Tool versions: 
-- Description:    Registers of the UART seen by the CPU: status (TDRE, RDRF,
--                 ORFE), receive data and transmit data. RxUnit gives its
--                 flags during one clock only: they are kept here until the
--                 CPU reads the character. A write to the transmit register
--                 gives the Load pulse of TxUnit. The command register holds the
--                 lock of the cartridge area and the bit that hides the
--                 expansion RAM.
--
--                 Use by the CPU:
--                   receive : wait for RDRF = 1, then read register 2
--                   send    : wait for TDRE = 1, then write register 3
--                   load a cartridge : write 1 in register 0, write the bytes
--                             in $A000-$BFFF, then write 0 in register 0
--                             before the game is started
--
-- Dependencies:   none
--
-- Revision: 
-- Revision 0.01 - File Created
-- Additional Comments: 
--   A CPU cycle lasts 49 or 50 clocks and Cs is active during the whole cycle:
--     * a read is done once, on the first clock of Cs. Data_Out then stays
--       stable until the CPU takes it, at the end of its cycle, even if a
--       character is received in the meantime (needed by the multicycle
--       constraint of the CPU in the xdc file);
--     * a write gives a single Load pulse, 2 clocks after its first clock.
--   Cs must go back to 0 between two reads, or between two characters
--   written. This is the case with LDA and STA: the CPU fetches the next
--   instruction from the memory between two accesses.
----------------------------------------------------------------------------------
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

entity UARTControler is
    Port ( Rst_n    : in  STD_LOGIC;                    -- Synchronous reset, active low
           Clk      : in  STD_LOGIC;                    -- System clock (50 MHz)
           Cs       : in  STD_LOGIC;                    -- Chip select, active high
           RW_n     : in  STD_LOGIC;                    -- 1 = CPU read, 0 = CPU write
           TDRE     : in  STD_LOGIC;                    -- TxUnit, level: 1 = ready
           ORFE     : in  STD_LOGIC;                    -- RxUnit, 1 clock: STOP bit error
           RDRF     : in  STD_LOGIC;                    -- RxUnit, 1 clock: character received
           Addr     : in  STD_LOGIC_VECTOR(1 downto 0); -- Register number
           Data_In  : in  STD_LOGIC_VECTOR(7 downto 0); -- Byte written by the CPU
           QRx_In   : in  STD_LOGIC_VECTOR(7 downto 0); -- Character from RxUnit
           Load     : out STD_LOGIC;                    -- To TxUnit, 1 clock: send QTx_Out
           Baudrate : out STD_LOGIC_VECTOR(1 downto 0); -- Command register: bit 0 = Cart_WE, bit 1 = No_Exp of MiniUART
           QTx_Out  : out STD_LOGIC_VECTOR(7 downto 0); -- Character to TxUnit
           Data_Out : out STD_LOGIC_VECTOR(7 downto 0)  -- Byte read by the CPU, 0 when not selected
         );
end UARTControler;

architecture Behavioral of UARTControler is

constant ACTIF      : std_logic := '1';
constant INACTIF    : std_logic := '0';

-- Active-low signals
constant nACTIF     : std_logic := '0';
constant nINACTIF   : std_logic := '1';

-----------------------------------------------------------------------------
-- Signals
-----------------------------------------------------------------------------
signal Load_R_Edge  : std_logic; -- 1 clock: start of a write to the transmit register
signal ORFE_R_Edge  : std_logic; -- 1 clock: STOP bit error
signal TDRE_R_Edge  : std_logic; -- 1 clock: end of a transmission
signal Load_Int     : std_logic; -- 1 during a write to the transmit register
signal CS_d         : std_logic; -- Cs delayed by one clock, to find its first clock

-- Shift registers used for the edge detection
signal sr_ORFE      : unsigned(2 downto 0);  
signal sr_Load      : unsigned(2 downto 0); 
signal sr_TDRE      : unsigned(2 downto 0);

-- Command register. The name is historical: the rate is now fixed
signal Int_Baudrate : std_logic_vector(1 downto 0);

--             Command register $00
-----------+--------+--------+--------+--------+--------+--------+--------+
--   0     |   0    |   0    |   0    |   0    |   0    | NOEXP  |  WE    |
-----------+--------+--------+--------+--------+--------+--------+--------+
-- WE  : 1 = the CPU can write in the cartridge area ($A000-$BFFF), 0 = locked.
--       0 after a reset. A jump to the reset vector does not clear it.
-- NOEXP : 1 = the expansion RAM is hidden: the CPU sees an unexpanded VIC-20,
--       0 = all the RAM. Same reset as WE. The KERNAL only looks for the RAM
--       when it starts: write this bit, then jump to the reset vector.
-- The rate is fixed by the generics of RxUnit and TxUnit (115200 baud).

--             Status register $01
-----------+--------+--------+--------+--------+--------+--------+--------+
--  RDRF   | ORFE   |  TDRE  |   0    |   0    |   0    |   0    |   0    |
-----------+--------+--------+--------+--------+--------+--------+--------+
-- RDRF : 1 = a character is available in the receive register,
-- ORFE : 1 = STOP bit error in a character received. An overrun (character
--        received before the previous one was read) is not reported,
-- TDRE : 1 = ready to send, 0 = transmission in progress.
-- The flags are read-only. RDRF and ORFE are cleared by the read of the receive
-- register, not by the read of the status. After the reset, status = $20.

-- Status register bits
constant TRCSR_RDRF : integer := 7; -- Receive Data Register Full
constant TRCSR_ORFE : integer := 6; -- Over Run Framing Error (framing only)
constant TRCSR_TDRE : integer := 5; -- Transmit Data Register Empty

--             Receive register $02
-----------+--------+--------+--------+--------+--------+--------+--------+
--    D7   |   D6   |   D5   |   D4   |   D3   |   D2   |   D1   |   D0   |
-----------+--------+--------+--------+--------+--------+--------+--------+
-- Last character received, read-only. Reads 0 if there is no new character.

--             Transmit register $03
-----------+--------+--------+--------+--------+--------+--------+--------+
--    D7   |   D6   |   D5   |   D4   |   D3   |   D2   |   D1   |   D0   |
-----------+--------+--------+--------+--------+--------+--------+--------+
-- Character to send, write-only (reads 0). Must be written when TDRE = 1: a
-- write during a transmission is ignored by TxUnit.

begin
-----------------------------------------------------------------------------
-- Flags and read side
-----------------------------------------------------------------------------
process(Clk)
variable RDRF_Locked   : std_logic;             -- A character is waiting for the CPU
variable TDRE_Locked   : std_logic;             -- The transmitter is ready
variable ORFE_Locked   : std_logic;             -- STOP bit error, kept for the CPU
variable QRx_In_locked : unsigned(7 downto 0);  -- Last character received
begin
  -- Wait for the rising edge
  if rising_edge(Clk) then
    if(Rst_n=nACTIF) then
      RDRF_Locked := INACTIF;
      ORFE_Locked := INACTIF;
      -- Ready to send, otherwise the CPU would wait for ever before the
      -- first character
      TDRE_Locked := ACTIF;
    --
    else
      -- Lock the RDRF flag and the character
      if(RDRF=ACTIF) then
	    -- A byte has been received. It replaces a byte not read yet
	    RDRF_Locked   := ACTIF;
	    QRx_In_locked := unsigned(QRx_In);
      end if;	
      
      -- Lock the TDRE flag
      if(TDRE_R_Edge=ACTIF) then
	    -- A byte has been transmitted
	    TDRE_Locked := ACTIF;
	  -- A new byte starts
	  elsif(Load_R_Edge=ACTIF) then
	    TDRE_Locked := INACTIF;	  
      end if;

      -- Lock the ORFE flag, cleared with RDRF
      if(ORFE_R_Edge=ACTIF) then
	    ORFE_Locked := ACTIF;	      
      end if;	       
       
      CS_d <= CS;
      -- Read request: done only on the first clock of Cs, then Data_Out
      -- keeps its value until the end of the CPU cycle
      if (Cs=ACTIF) and (Rw_n=ACTIF) then
        if(CS_d=INACTIF) then
          case To_integer(unsigned(Addr)) is
            -- $9C00, command register
            when 0 =>
              Data_Out <= "000000"&Int_Baudrate;
          
            -- $9C01, status register. Bits 4..0 stay at 0
            when 1 =>
              -- Ready to send
              Data_Out(TRCSR_TDRE) <= TDRE_Locked;
              -- Character available
	          Data_Out(TRCSR_RDRF) <= RDRF_Locked;
              -- STOP bit error
	          Data_Out(TRCSR_ORFE) <= ORFE_Locked;
      
            -- $9C02, receive register
            when 2 =>
              -- Only if a character is waiting, otherwise 0 is read
              if (RDRF_Locked=ACTIF) then
                -- Clear the byte-present and error flags
                RDRF_Locked := INACTIF;
                ORFE_Locked := INACTIF;
		  	    -- Fetch the data
                Data_Out    <= std_logic_vector(QRx_In_locked);
              end if; 
        
            -- $9C03, transmit register: write-only
            when others =>
              Data_Out <= x"00";
          end case;
        end if;
      -- Not selected, or write: 0
      else
        Data_Out <= x"00";
      end if;
    end if;
  end if;
end process;

-----------------------------------------------------------------------------
-- Write side
-----------------------------------------------------------------------------
process(Clk)
begin
  if Rising_edge(Clk) then 
    if (Rst_n=nACTIF) then
      Load_Int     <= INACTIF;
      -- Cartridge area locked
      Int_Baudrate <= "00";
    --
    else
      Load_Int <= INACTIF;
      -- CPU write. Load_Int stays at 1 during the whole write
      if (CS=ACTIF) and (Rw_n=INACTIF) then     
        case To_integer(unsigned(Addr)) is
          -- $9C00, command register: lock of the cartridge area
          when 0 =>  
            Int_Baudrate <= Data_In(1 downto 0);
          -- $9C03, character to send, taken by TxUnit if it is ready
          when 3 => 
            Load_Int <= ACTIF; 
            QTx_Out  <= Data_In; 
          -- $9C01 and $9C02 are read-only
          when others =>
            Int_Baudrate <= Int_Baudrate;
        end case;
      end if;
    end if;  
  end if;
end process;

-----------------------------------------------------------------------------
-- Edge detection. The reset loads the present level of each signal, to avoid
-- a false edge (and a false character) after the reset
-----------------------------------------------------------------------------
process(Clk)
begin
  if Rising_edge(Clk) then 
    if(Rst_n=nACTIF) then
      sr_ORFE <= (others=>ORFE);
      sr_Load <= (others=>Load_Int);
      sr_TDRE <= (others=>TDRE);
    --
    else
      sr_ORFE <= sr_ORFE(1 downto 0)&ORFE;
      sr_Load <= sr_Load(1 downto 0)&Load_Int;  
      sr_TDRE <= sr_TDRE(1 downto 0)&TDRE;
    end if;
  end if;
end process;

-- Start of a write to the transmit register
Load_R_Edge <= ACTIF when (sr_Load(2 downto 1)="01") else 
               INACTIF;
-- STOP bit error
ORFE_R_Edge <= ACTIF when (sr_ORFE(2 downto 1)="01") else 
               INACTIF; 
-- End of a transmission
TDRE_R_Edge <= ACTIF when (sr_TDRE(2 downto 1)="01") else 
              INACTIF; 

-- Bit 0 becomes Cart_WE in MiniUART
Baudrate <= Int_Baudrate;

-- One single pulse per character written
Load <= Load_R_Edge;

end Behavioral;

