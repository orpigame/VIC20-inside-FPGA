----------------------------------------------------------------------------------
-- Author: Denis Laurens 
-- 
-- Create Date:    19:36:55 03/24/2015 
-- Design Name: 
-- Module Name:    TxUnit - Behavioral 
-- Project Name: 
-- Target Devices: XC7A15T
-- Tool versions: 
-- Description:    Serial transmitter: START + 8 data bits (bit 0 first) + 2
--                 STOP bits, no parity.
--                 A pulse on Load copies Qin and starts the transmission.
--                 Each bit lasts OneBitDelay+1 clocks, counted from Load.
--
--                 TDRE : 1 = ready for a character. Goes to 0 with Load, comes
--                        back to 1 at the end of the 2nd STOP bit. A Load
--                        during a transmission is ignored.
--
-- Dependencies:   none
--
-- Revision: 
-- Revision 0.01 - File Created
-- Additional Comments:
--
----------------------------------------------------------------------------------
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

entity TxUnit is
    generic (FREQUENCE_BASE : integer := 50000000; -- System clock (Clk) frequency, in Hz
             BAUDRATE       : integer := 115200);  -- Line rate, in bits per second
    Port ( Rst_n : in  STD_LOGIC;                     -- Synchronous reset, active low
           Clk   : in  STD_LOGIC;                     -- System clock
           Load  : in  STD_LOGIC;                     -- 1 clock: send Qin
           Qin   : in  STD_LOGIC_VECTOR (7 downto 0); -- Character to send, read with Load
           TX    : out STD_LOGIC;                     -- Serial line, 1 when idle
           TDRE  : out STD_LOGIC                      -- 1 = ready, 0 = transmission in progress
         );
end TxUnit;

architecture Behavioral of TxUnit is

constant ACTIF             : std_logic := '1';
constant INACTIF           : std_logic := '0';

-- Active-low signals
constant nACTIF            : std_logic := '0';
constant nINACTIF          : std_logic := '1';

-- Counter load value: the counter goes down to 0, hence the -1
-- (50 MHz and 115200 baud: 434 clocks per bit)
constant OneBitDelay       : integer :=(FREQUENCE_BASE/BAUDRATE)-1;  

begin
-------------------------------------------
--            Serialization
-- State 0 : idle, wait for Load
-- State 1 : transmission of the 11 bits
-- State 2 : end, ready again (one clock)
-------------------------------------------
process(Clk)
variable Qout    : unsigned(10 downto 0); -- Shift register, bit 0 is on the line
variable State   : integer range 0 to 2;
variable Cnt_Bit : integer range 0 to 10; -- Number of the bit being sent (0 = START)
variable Cnt     : integer range 0 to OneBitDelay; -- Clocks left before the next bit
begin
  if rising_edge(Clk) then
    if(Rst_n=nACTIF) then
      TDRE    <= ACTIF;      -- Ready, nothing to send
      State   := 0;    
      Cnt_Bit := 0;
      Cnt     := OneBitDelay;
      Qout    := "11111111111"; -- The line is held high
    --
    else
      case State is
        -- Idle, the line stays at 1
        when 0 =>
          -- Wait for the pulse to start processing
          if (Load=ACTIF) then
            TDRE       <= INACTIF;      -- Transmission in progress
            Cnt_Bit    := 0;
            Cnt        := OneBitDelay;
            Qout       := "11"&unsigned(Qin)&'0'; -- 2 STOP bits + data + START bit
            State      := 1;
          end if;
      
        -- Transmission: the next bit is shifted at the end of each bit time
        when 1 =>
          if(Cnt=0) then
            -- End of the 2nd STOP bit
            if(Cnt_Bit=10) then 
              State := 2; 
            --
            else
              Cnt_Bit := Cnt_Bit + 1;
            end if;
            Cnt  := OneBitDelay;
            Qout := '1'&Qout(10 downto 1);       -- shift, the line goes back to 1
          --
          else
            Cnt := Cnt - 1;
          end if;
        -- End of the character
        when others => 
          TDRE  <= ACTIF; -- Ready for the next character
          State := 0;
      end case;
    end if;
    -- Output register: no glitch on the line
    TX <= Qout(0);   
  end if;
end process;

end Behavioral;

