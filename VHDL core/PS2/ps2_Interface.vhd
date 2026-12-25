----------------------------------------------------------------------------------
-- Company: 
-- Author: Denis Laurens 
-- 
-- Create Date:    09:41:40 23/12/2026 
-- Design Name: 
-- Module Name:    ps2_Interface - Behavioral 
-- Project Name: 
-- Target Devices: XC7A35T 
-- Tool versions: 
-- Description: 
--   PS/2 keyboard receiver. It deserializes the frames sent by the keyboard,
--   checks them and gives the scan code on ps2_code.
--
--   ps2_code_new is high for one clk cycle when a new scan code is available.
--   ps2_code changes at the same time and keeps its value until the next one.
--   The scan codes are given as received: E0 (extended key) and F0 (key
--   released) are ordinary codes here, the keyboard decoder handles them.
--   A frame with an error is ignored, no code is given.
--   Receive only: nothing is sent to the keyboard.
--
--
-- Revision: 
-- Revision 0.01 - File Created
-- Revision 0.02 - Filter added on ps2_clk
-- Additional Comments: 
--
-- COMMUNICATION PROTOCOL
-- Communication is synchronous serial, so there are 2 lines, one for
-- the clock (CLK) and the other for the data (DATA). The keyboard drives both.
-- A frame is made of 11 bits:
--   START bit (0), 8 data bits (D0 first), odd parity bit, STOP bit (1).
-- The clock period is between 60 us and 100 us (10 kHz to 16.7 kHz); both lines
-- stay high between two frames.
-- The keyboard changes the data while the clock is high; the data is valid on
-- the falling edge of the clock.
--
-- PS2 CLK
--  _________     ___     ___     ___     ___     ___     ___     ___     ___     ___     ___     ___________
--           |   |   |   |   |   |   |   |   |   |   |   |   |   |   |   |   |   |   |   |   |   |
--           |___|   |___|   |___|   |___|   |___|   |___|   |___|   |___|   |___|   |___|   |___|
--           ^       ^       ^       ^       ^       ^       ^       ^       ^       ^       ^  data read
--
-- PS2 DATA
--  _______         _______ _______ _______ _______ _______ _______ _______ _______ _______ _________________
--         | START |   D0  |   D1  |   D2  |   D3  |   D4  |   D5  |   D6  |   D7  |  PAR  |  STOP
--         |_______|_______|_______|_______|_______|_______|_______|_______|_______|_______|
--
-- RECEPTION
-- 1. ps2_clk and ps2_data are synchronized on clk.
-- 2. ps2_clk is filtered: a new level is accepted only if it stays stable for
--    256 clk cycles (about 5 us at 50 MHz), so glitches are not taken as bits.
-- 3. One bit is shifted into ps2_word on each falling edge of the filtered clock.
-- 4. After 11 bits, the START, parity and STOP bits are checked.
-- 5. If the clock stops for 250 us during a frame, the frame is dropped and the
--    module waits for a new START bit.
------------------------------------------------------------------------------------------------------------------------------
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

entity ps2_Interface is
  generic (FREQUENCE_BASE : integer := 50000000); -- System clock (clk) frequency, in Hz
 
  port( Rst_n        : in  std_logic;                     -- Synchronous reset, active low
        clk          : in  std_logic;                     -- System clock
        ps2_clk      : in  std_logic;                     -- PS/2 keyboard clock
        ps2_data     : in  std_logic;                     -- PS/2 keyboard data
        ps2_code_new : out std_logic;                     -- High for one clk cycle: new scan code
        ps2_code     : out std_logic_vector(7 downto 0)   -- Last scan code received
       ); 
end ps2_Interface;

architecture BEHAVIORAL of ps2_Interface is

-- TimeOut: longest time allowed between two bits of a frame, in clk cycles.
-- It must be longer than the slowest clock period (100 us).
constant PS2_Freq    : integer := 4000; -- 4 kHz, i.e. 250 us
constant TimeOut     : integer :=(FREQUENCE_BASE/PS2_Freq)-1;

-- Active-high signals
constant ACTIF       : std_logic := '1';
constant INACTIF     : std_logic := '0';

-- Active-low signals
constant nACTIF      : std_logic := '0';
constant nINACTIF    : std_logic := '1';

signal Bit_F_Edge    : std_logic;                     -- Falling edge of ps2_clk, one clk cycle: a bit is ready
signal Parity        : std_logic;                     -- '0' when the START, parity and STOP bits are all correct
signal QA_d          : std_logic;                     -- ps2_data synchronizer, first stage
signal QB_d          : std_logic;                     -- ps2_data synchronizer, second stage
signal Clk_Flt       : std_logic;                     -- Filtered PS/2 clock
signal Clk_Flt_d     : std_logic;                     -- Filtered PS/2 clock, one cycle later
signal Sr_Ps2_Clk    : unsigned(2 downto 0);          -- ps2_clk synchronizer, bit 1 is used by the filter
signal Flt_Cnt       : unsigned(7 downto 0);          -- Duration of the new level, in clk cycles
signal ps2_word      : unsigned(10 downto 0);         -- Received frame: 0 = START, 8..1 = D7..D0, 9 = parity, 10 = STOP

begin

--------------------------------------------
-- Synchronization of the PS/2 inputs and --
-- filter on the PS/2 clock               --
--------------------------------------------
process(Clk) 
begin
  if rising_edge(Clk) then
    if(Rst_n=nACTIF) then
      Sr_Ps2_Clk <= (others=>ps2_clk);
      Clk_Flt    <= ps2_clk;
      Clk_Flt_d  <= ps2_clk;
      Flt_Cnt    <= (others=>'0');
    --
    else
      Sr_Ps2_Clk <= Sr_Ps2_Clk(1 downto 0)&ps2_clk;
      QA_d       <= ps2_data;
      QB_d       <= QA_d;
      Clk_Flt_d  <= Clk_Flt;
      -- No change, or the glitch is over
      if(Sr_Ps2_Clk(1)=Clk_Flt) then
        Flt_Cnt <= (others=>'0');
      -- The new level has been stable for 256 cycles: accepted
      elsif(Flt_Cnt=255) then
        Clk_Flt <= Sr_Ps2_Clk(1);
        Flt_Cnt <= (others=>'0');
      --
      else
        Flt_Cnt <= Flt_Cnt + 1;
      end if;
    end if;
  end if;
end process;

-- Falling edge of the filtered clock
Bit_F_Edge <= ACTIF when(Clk_Flt_d='1' and Clk_Flt='0') else
              INACTIF;
              
--------------------------------------------
-- Frame decoding                         --
--                                        --
-- State 0: prepares a new frame          --
-- State 1: receives the 11 bits          --
-- State 2: checks the START bit          --
-- State 3: checks the whole frame and    --
--          gives the scan code           --
--                                        --
-- Any error or timeout goes back to      --
-- state 0 without giving a code.         --
--------------------------------------------
process(Clk)
variable State       : integer range 0 to 2;       -- State of the reception
variable Bit_Counter : integer range 0 to 10;      -- Bits already received in the frame
variable Cnt         : integer range 0 to TimeOut; -- clk cycles since the last bit
begin
  if rising_edge(Clk) then
    if(Rst_n=nACTIF) then
      State       := 0;
      Bit_Counter := 0;
      Cnt         := 0;
    --
    else
      case State is
        -- New frame: clears the counters. ps2_code_new goes back to 0 here,
        -- so it lasts only one cycle
        when 0 =>
          Bit_Counter  := 0;
          Cnt          := 0;
          State        := 1;
          ps2_code_new <= INACTIF;
        -- Bit shifting: waits for the 11 bits of the frame
        when 1 => 
          -- Falling edge: shifts one bit in, from the left. After 11 bits the
          -- START bit (first received) is in ps2_word(0). The timeout restarts
          if(Bit_F_Edge=ACTIF ) then
            Cnt :=0;
            ps2_word <= QB_d & ps2_word(10 downto 1);
            -- This is the 11th bit (STOP): the frame is complete
            if(Bit_Counter=10) then
              State := 2;
            --
            else 
              Bit_Counter := Bit_Counter + 1;
            end if;
          end if;
            
          -- TimeOut counter: stopped until the START bit is received
          if(Bit_Counter=0) then
            Cnt := 0;
          -- No bit for 250 us: the frame is dropped
          elsif(Cnt=TimeOut) then
            State := 0;
	      --  
	      else
	        Cnt   := Cnt + 1;
	      end if;   

        -- Check the parity and STOP bits: the scan code is given only if the
        -- frame is correct
        when others =>
          if(Parity=INACTIF) then
            ps2_code_new <= ACTIF;
            ps2_code     <= std_logic_vector(ps2_word(8 downto 1));
          end if; 
          State := 0;          
      end case; 
    end if;
  end if;
end process;
    
-- Parity, START and STOP consistency check: '0' when the frame is correct.
-- START must be 0, STOP must be 1, and the number of 1s in D7..D0 plus the parity
-- bit must be odd (the xor of these 9 bits is 1).
Parity <= not (not ps2_word(0) and ps2_word(10) and (ps2_word(9) xor ps2_word(8) xor
               ps2_word(7) xor ps2_word(6) xor ps2_word(5) xor ps2_word(4) xor 
               ps2_word(3) xor ps2_word(2) xor ps2_word(1)));  

end BEHAVIORAL;
