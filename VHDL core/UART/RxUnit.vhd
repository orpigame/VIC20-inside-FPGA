----------------------------------------------------------------------------------
-- Author: Denis Laurens 
-- 
-- Create Date:    20:50:13 03/23/2015 
-- Design Name: 
-- Module Name:    RxUnit - Behavioral 
-- Project Name: 
-- Target Devices: XC7A15T
-- Tool versions: 
-- Description:    Serial receiver: START + 8 data bits (bit 0 first) + 2 STOP
--                 bits, no parity.
--                 The line is not oversampled. The falling edge of the start
--                 bit starts a counter: half a bit later the start bit is
--                 checked in its middle, then one sample is taken every bit,
--                 so always in the middle of the bits. The counter starts
--                 again with each character: the error of the rate does not
--                 add up from one character to the next.
--
--                 RDRF : 1 during one clock, a character is in Qout
--                 ORFE : 1 during the same clock if a STOP bit was 0
--                 Qout : valid from the RDRF pulse until the next character
--                        starts to be shifted
--
-- Dependencies:   none
--
--
-- Revision: 
-- Revision 0.01 - File Created
-- Additional Comments: 
--   RDRF comes in the middle of the 2nd STOP bit: half a bit is left to be
--   ready for the next start bit. A character with a bad STOP bit is
--   also given (RDRF and ORFE together).
----------------------------------------------------------------------------------
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

entity RxUnit is
    generic (FREQUENCE_BASE : integer := 50000000; -- System clock (Clk) frequency, in Hz
             BAUDRATE       : integer := 115200);  -- Line rate, in bits per second
    Port ( Rst_n : in  STD_LOGIC;                    -- Synchronous reset, active low
           Clk   : in  STD_LOGIC;                    -- System clock
           RX    : in  STD_LOGIC;                    -- Serial line, asynchronous, 1 when idle
           ORFE  : out STD_LOGIC;                    -- 1 clock: STOP bit error
           RDRF  : out STD_LOGIC;                    -- 1 clock: character received
           Qout  : out STD_LOGIC_VECTOR (7 downto 0) -- Character received
         );
end RxUnit;

architecture Behavioral of RxUnit is

constant ACTIF             : std_logic := '1';
constant INACTIF           : std_logic := '0';

-- Active-low signals
constant nACTIF            : std_logic := '0';
constant nINACTIF          : std_logic := '1';

-- Counter load values: the counter goes down to 0, hence the -1
-- (50 MHz and 115200 baud: 217 clocks for half a bit, 434 for a bit)
constant HalfBitDelay      : integer :=(FREQUENCE_BASE/(2*BAUDRATE))-1;  
constant OneBitDelay       : integer :=(FREQUENCE_BASE/BAUDRATE)-1;
 
signal Start_bit           : std_logic;                    -- 1 clock: falling edge of RX
signal sr_rx               : std_logic_vector(2 downto 0); -- RX delayed, (1) = synchronised line

begin

------------------------------------------------------------------------
--                      RX line synchronisation                       --
-- RX is asynchronous to Clk: only sr_rx(1) and sr_rx(2) are used.    --
-- The reset loads the level of the line, to avoid a false edge.      --
------------------------------------------------------------------------
process(Clk)
begin
  if Rising_Edge(Clk) then
    if(Rst_n=nACTIF) then
      sr_rx <= (others=>RX);
    --
    else
      sr_rx <= sr_rx(1 downto 0)&RX;
    end if;
  end if;
  end process;

-- Falling edge of the line: perhaps a start bit, checked in state 1
Start_bit <= ACTIF when(sr_rx(2 downto 1)="10") else
             INACTIF;

------------------------------------------------------------------------
--                            Deserialization                         --
-- State 0 : wait for the falling edge of the start bit               --
-- State 1 : first half of the start bit, the line must stay at 0     --
-- State 2 : 10 samples, one per bit (8 data bits, 2 STOP bits)       --
-- State 3 : check of the STOP bits, character given (one clock)      --
------------------------------------------------------------------------
process(Clk)
-- Shift register, the bits enter on the left. At the end of a character:
-- (0) = START, (8 downto 1) = data, (10 downto 9) = STOP bits
variable QShift      : unsigned(10 downto 0);
variable Cnt         : integer range 0 to OneBitDelay; -- Clocks left before the next sample
variable State       : integer range 0 to 3;
variable Cnt_Bit     : integer range 0 to 9; -- Samples taken after the start bit
begin
  if Rising_Edge(Clk) then
    if(Rst_n=nACTIF) then
      ORFE       <= INACTIF;    
      RDRF       <= INACTIF;
      QShift     := (others=>'1');
      Cnt_Bit    := 0; 
      State      := 0;  
    --
    else
      case State is
        -- Wait for the start bit. RDRF and ORFE last only one clock
        when 0 =>
          Cnt     := HalfBitDelay;
          Cnt_Bit := 0; 
          if(Start_bit=ACTIF) then
             State := 1;
          end if;
          RDRF <= INACTIF;
          ORFE <= INACTIF; 
        -- First half of the start bit
        when 1 =>
          if(sr_rx(1)='1') then
            State := 0;       -- glitch, not a real start bit
          --
          -- Middle of the start bit: first sample, then one every bit
          elsif(Cnt=0) then
            Cnt    := OneBitDelay;
            QShift := sr_rx(1)&QShift(10 downto 1);
            State  := 2;
          --
          else
            Cnt := Cnt - 1;
          end if;
        -- Data bits then STOP bits: one sample in the middle of each
        when 2 =>
          if(Cnt=0) then 
            -- 10th sample = 2nd STOP bit: the character is complete
            if(Cnt_Bit=9) then
              State  := 3;  
            --
            else
              Cnt     := OneBitDelay;
              Cnt_Bit := Cnt_Bit + 1;
            end if;
            QShift := sr_rx(1)&QShift(10 downto 1);
          --
          else
            Cnt := Cnt - 1;
          end if; 
        -- End of the character
        when others => 
          State := 0;        
          -- Data format check: the last two bits must be 1 (2 STOP bits).
          -- The START bit has already been checked in state 1.
          if(QShift(10 downto 9)/="11") then
            ORFE <= ACTIF;
          end if;
          -- A character has been received, even if a STOP bit is wrong
          RDRF <= ACTIF;          
      end case;
    -- Data bits, without START and STOP
    Qout <= std_logic_vector(QShift(8 downto 1));  
    end if;
  end if; 
end process;


end Behavioral;

