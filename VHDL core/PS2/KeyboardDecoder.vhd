----------------------------------------------------------------------------------
-- Engineer:       Denis Laurens
-- 
-- Create Date: 11.05.2025 12:23:47
-- Design Name: 
-- Module Name:    KeyboardDecoder - Behavioral 
-- Project Name: 
-- Target Devices: XC7A35T
-- Tool versions: 
-- Description: 
--   VIC-20 keyboard and joystick made from a PS/2 AZERTY keyboard.
--   It receives the PS/2 scan codes given by ps2_Interface, keeps the key being
--   pressed, and answers to the keyboard scan of the KERNAL as the 8 x 8 matrix
--   of the VIC-20 does.
--
--   One normal key at a time: the last one pressed has priority. The four modifiers
--   (left SHIFT, right SHIFT, CTRL and C=) are stored apart and added to this key.
--   The up and left arrows give the down and right cursor keys with SHIFT.
--   RESTORE is not in the matrix: it has its own output, for CA1 of VIA 1 (NMI).
--   The key repeat is done by the KERNAL, not by this module.
--   The matrix can be read in both directions: columns driven and rows read, as the
--   KERNAL does, or rows driven and columns read, as some games do.
--   The keypad is the joystick: these keys are not keys of the matrix.
--
-- Revision: 
-- Revision 0.01 - File Created
-- Revision 0.02 - VIC-20 matrix, modifiers only on their own column, E0 12 / E0 59 ignored
-- Revision 0.03 - RESTORE output, up and left arrows
-- Revision 0.04 - Joystick on the keypad, matrix readable in both directions
-- Additional Comments: 
--
-- KEYBOARD SCAN
-- The KERNAL uses the two ports of VIA 2:
--   PB7..PB0 ($9120), output, selects the columns: 0 = column selected.
--   PA7..PA0 ($9121), input, reads the rows: 0 = key pressed, $FF = no key.
-- It first drives all the columns low to know if a key is pressed. If so, it
-- selects the columns one by one, from PB0 to PB7, and reads the rows each time.
--
-- PORTB timing (PB7..PB0), 0 = column selected
--
--       all low   then one column at a time
--      __          ____     _________________________________________
-- PB0    |________|    |___|
--      __          _________     ____________________________________
-- PB1    |________|         |___|
--      __          ______________     _______________________________
-- PB2    |________|              |___|
--      __          ___________________     __________________________
-- PB3    |________|                   |___|
--      __          ________________________     _____________________
-- PB4    |________|                        |___|
--      __          _____________________________     ________________
-- PB5    |________|                             |___|
--      __          __________________________________     ___________
-- PB6    |________|                                  |___|
--      __          _______________________________________     ______
-- PB7    |________|                                       |___|
--
-- VIC-20 KEYBOARD MATRIX (<- and ^ are the arrow characters, CRSR_D = cursor down,
-- CRSR_R = cursor right)
--
--             |  PB7   |  PB6   |  PB5   |  PB4   |  PB3   |  PB2   |  PB1   |  PB0   |
--             |--------|--------|--------|--------|--------|--------|--------|--------|
-- PA0 (row 0) |   2    |   Q    |   C=   | SPACE  |  STOP  |  CTRL  |   <-   |   1    |
-- PA1 (row 1) |   4    |   E    |   S    |   Z    |L.SHIFT |   A    |   W    |   3    |
-- PA2 (row 2) |   6    |   T    |   F    |   C    |   X    |   D    |   R    |   5    |
-- PA3 (row 3) |   8    |   U    |   H    |   B    |   V    |   G    |   Y    |   7    |
-- PA4 (row 4) |   0    |   O    |   K    |   M    |   N    |   J    |   I    |   9    |
-- PA5 (row 5) |   -    |   @    |   :    |   .    |   ,    |   L    |   P    |   +    |
-- PA6 (row 6) |  HOME  |   ^    |   =    |R.SHIFT |   /    |   ;    |   *    | POUND  |
-- PA7 (row 7) |   F7   |   F5   |   F3   |   F1   | CRSR_D | CRSR_R | RETURN |  DEL   |
--
-- PC KEYS USED FOR THE KEYS THAT AN AZERTY KEYBOARD DOES NOT HAVE AT THE SAME PLACE
--   STOP   : Esc            C=     : left Alt       CTRL   : left Ctrl
--   DEL    : Backspace      HOME   : Home           <-     : key left of 1
--   @      : key right of M ^      : key right of P POUND  : key right of ^
--   -      : key right of 0 +      : keypad +       /      : key left of right SHIFT
--   .      : < > key        RESTORE: Page Up
--
-- CURSOR KEYS
--   down arrow  E0 72 : CRSR_D             up arrow    E0 75 : CRSR_D + SHIFT
--   right arrow E0 74 : CRSR_R             left arrow  E0 6B : CRSR_R + SHIFT
--
-- JOYSTICK (keypad), output Joystick, 0 = pressed
--   8 : 75, up    (bit 0)     2 : 72, down  (bit 1)     4 : 6B, left  (bit 2)
--   6 : 74, right (bit 3)     0 : 70, fire  (bit 4)
--   The arrow keys and Insert send the same codes after E0: they are not the joystick.
--   The keypad codes are not stored in Key: a direction neither moves the cursor nor
--   releases the key being pressed. Several directions and fire can be pressed together.
--------------------------------------------------------------------------------------------------
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

entity KeyboardDecoder is
    Port ( Rst_n    : in  STD_LOGIC;                    -- Synchronous reset, active low
           Clk      : in  STD_LOGIC;                    -- System clock
		   ps2_new  : in  STD_LOGIC;                    -- High for one Clk cycle: new scan code
		   ps2_code : in  STD_LOGIC_VECTOR(7 downto 0); -- PS/2 scan code
		   Column   : in  STD_LOGIC_VECTOR(7 downto 0); -- VIA 2 port B, 0 = column selected
		   Restore  : out STD_LOGIC;                    -- RESTORE key, 0 = pressed, to CA1 of VIA 1
		   Joystick : out std_logic_vector(4 downto 0); -- Keypad, 0 = pressed: fire, right, left, down, up
		   Row_Sel  : in  STD_LOGIC_VECTOR(7 downto 0); -- VIA 2 port A, 0 = row driven low (reverse scan)
		   Col_Out  : out STD_LOGIC_VECTOR(7 downto 0); -- VIA 2 port B, 0 = key pressed (reverse scan)
           Row      : out STD_LOGIC_VECTOR(7 downto 0)  -- VIA 2 port A, 0 = key pressed
          );
end KeyboardDecoder;

architecture Behavioral of KeyboardDecoder is

-- Active-high signals
constant ACTIF             : std_logic := '1';
constant INACTIF           : std_logic := '0';

-- Active-low signals
constant nACTIF            : std_logic := '0';
constant nINACTIF          : std_logic := '1';

-- Scan codes of the modifiers
constant L_SHIFT_SCANCODE  : unsigned(7 downto 0) := x"12"; -- LEFT SHIFT key ScanCode
constant R_SHIFT_SCANCODE  : unsigned(7 downto 0) := x"59"; -- RIGHT SHIFT key ScanCode
constant L_CTRL_SCANCODE   : unsigned(7 downto 0) := x"14"; -- LEFT CTRL key ScanCode
constant L_ALT_SCANCODE    : unsigned(7 downto 0) := x"11"; -- LEFT ALT key ScanCode, used as C=
constant RESTORE_SCANCODE  : unsigned(7 downto 0) := x"7D"; -- PAGE UP key ScanCode

-- Scan codes of the joystick (keypad, without E0)
constant J_8_SCANCODE      : unsigned(7 downto 0) := x"75"; -- Keypad 8 ScanCode, up
constant J_2_SCANCODE      : unsigned(7 downto 0) := x"72"; -- Keypad 2 ScanCode, down
constant J_4_SCANCODE      : unsigned(7 downto 0) := x"6B"; -- Keypad 4 ScanCode, left
constant J_6_SCANCODE      : unsigned(7 downto 0) := x"74"; -- Keypad 6 ScanCode, right
constant J_0_SCANCODE      : unsigned(7 downto 0) := x"70"; -- Keypad 0 ScanCode, fire

signal BreakCode           : boolean;   -- F0 received: the next code is a released key
signal E0_Flag             : boolean;   -- Extended key flag (E0 received)
signal Auto_Shift          : boolean;   -- Up or left arrow pressed: SHIFT is added
signal L_SHIFT             : boolean;   -- Left SHIFT key flag
signal R_SHIFT             : boolean;   -- Right SHIFT key flag
signal L_CTRL              : boolean;   -- CTRL key flag
signal L_ALT               : boolean;   -- Left ALT key flag (C= key)

signal Key                 : unsigned(7 downto 0); -- Scan code of the key being pressed, $FF = no key
signal Row_Int             : unsigned(7 downto 0); -- Row of Key, 0 = its PA line
signal Col_Int             : unsigned(8 downto 0); -- Column of Key, 0 = its PB line (bit 8 not used)

signal Scancode            : integer range 0 to 4; -- Type of the received code: 0 to 3 = modifier, 4 = normal key
signal Joy_Scancode        : integer range 0 to 5; -- Joystick bit of the received code, 5 = not a joystick key

begin
------------------------------------------------------
-- Storage of the key, modifiers and joystick       --
--                                                  --
-- Codes sent by the keyboard:                      --
--   key pressed           XX                       --
--   key released          F0 XX                    --
--   extended key pressed  E0 XX                    --
--   extended key released E0 F0 XX                 --
--                                                  --
-- Examples:                                        --
--   A pressed             15                       --
--   A released            F0 15                    --
--   right arrow pressed   E0 74                    --
--   right arrow released  E0 F0 74                 --
--   SHIFT + A pressed     12 15                    --
--   SHIFT + A released    F0 15 F0 12              --
--                                                  --
-- The keyboard repeats the code of a key that      --
-- stays pressed: it stores the same value again.   --
--                                                  --
-- An extended key is stored like a normal one:     --
-- only the code after E0 is used. E0_Flag is still --
-- TRUE when this code is received: it separates    --
-- the arrows and Insert from the keypad.           --
------------------------------------------------------
process(Clk)
variable Joystick_i : unsigned(4 downto 0);
begin
  if rising_edge(Clk) then
    if(Rst_n=nACTIF) then
      L_SHIFT    <= FALSE;    
      R_SHIFT    <= FALSE;    
      L_CTRL     <= FALSE;      
      L_ALT      <= FALSE;      
      BreakCode  <= FALSE;
      E0_Flag    <= FALSE;
      Restore    <= nINACTIF;
      Key        <= (others=>'1');
      Joystick_i := (others=>'1'); 
    --
    else
      -- New scan code
      if(ps2_new=ACTIF) then
        -- Extended key --> E0 XX or E0 F0 XX
        if(ps2_code=x"E0") then
          E0_Flag <= TRUE;

        -- Filtering of released keys
        -- Break Code --> F0 XX (BreakCode indicating a released key)
        elsif(ps2_code=x"F0") then
          BreakCode <= TRUE;

        -- Fake SHIFT sent by the keyboard around the arrow keys (E0 12, E0 F0 12,
        -- E0 59, E0 F0 59): ignored, the real SHIFT keys are never sent with E0
        elsif(E0_Flag and (Scancode=0 or Scancode=1)) then
          E0_Flag   <= FALSE;
          BreakCode <= FALSE;
                 
        -- Code after F0: this key is released
        elsif(BreakCode) then
          case Scancode is
            when 0      => L_SHIFT <= FALSE; 
            --
            when 1      => R_SHIFT <= FALSE;   
            --
            when 2      => L_CTRL  <= FALSE;    
            --
            when 3      => L_ALT   <= FALSE;  
            --
            -- RESTORE and the joystick are not matrix keys: Key does not change.
            -- The key is cleared only if it is the one released: a newer key stays
            when others =>
              if(unsigned(ps2_code)=RESTORE_SCANCODE) then
                Restore <= nINACTIF;
              --
              elsif(Key=unsigned(ps2_code) and Joy_Scancode=5) then
                Key <= (others=>'1');
              end if;
          end case;     
          
          -- Joystick: direction or fire released
          case Joy_Scancode is
            -- Up
            when 0      => Joystick_i(0) := ACTIF;
            -- Down
            when 1      => Joystick_i(1) := ACTIF;   
            -- Left
            when 2      => Joystick_i(2) := ACTIF;   
            -- Right
            when 3      => Joystick_i(3) := ACTIF;   
            -- Fire
            when 4      => Joystick_i(4) := ACTIF;    
            -- 
            when others =>
              Null;
          end case;
              
          BreakCode <= FALSE; 
          E0_Flag   <= FALSE;
        -- Key pressed
        else
          E0_Flag <= FALSE;
          case Scancode is
            when 0      => L_SHIFT  <= TRUE; 
            --
            when 1      => R_SHIFT  <= TRUE;   
            --
            when 2      => L_CTRL   <= TRUE;    
            --
            when 3      => L_ALT    <= TRUE;  
            -- RESTORE does not replace Key, so that STOP + RESTORE works.
            -- The joystick does not replace it either.
            -- Normal key: it replaces the previous one
            when others => 
              if(unsigned(ps2_code)=RESTORE_SCANCODE) then
                Restore <= nACTIF;
              --
              elsif(Joy_Scancode=5) then
                Key     <= unsigned(ps2_code);
              end if;
          end case;   
          
          -- Joystick: direction or fire pressed
          case Joy_Scancode is
            -- Up
            when 0      => Joystick_i(0) := INACTIF;
            -- Down
            when 1      => Joystick_i(1) := INACTIF;   
            -- Left
            when 2      => Joystick_i(2) := INACTIF;   
            -- Right
            when 3      => Joystick_i(3) := INACTIF;   
            -- Fire
            when 4      => Joystick_i(4) := INACTIF;    
            -- 
            when others =>
              Null;
          end case;
        end if;
      end if;
    end if;
    Joystick <= std_logic_vector(Joystick_i);
  end if;
end process;

-- The VIC-20 has only two cursor keys, down and right. The up and left arrows are
-- the same keys with SHIFT, so SHIFT is added as long as one of them is pressed
Auto_Shift <= (Key=x"75") or (Key=x"6B");

-- Type of the received code
Scancode <= 0 when(unsigned(ps2_code)=L_SHIFT_SCANCODE) else
            1 when(unsigned(ps2_code)=R_SHIFT_SCANCODE) else
            2 when(unsigned(ps2_code)=L_CTRL_SCANCODE)  else
            3 when(unsigned(ps2_code)=L_ALT_SCANCODE)   else
            4;
            
-- Joystick key of the received code. After E0, it is an arrow key or Insert
Joy_Scancode <= 5 when(E0_Flag) else
                0 when(unsigned(ps2_code)=J_8_SCANCODE) else
                1 when(unsigned(ps2_code)=J_2_SCANCODE) else
                2 when(unsigned(ps2_code)=J_4_SCANCODE) else
                3 when(unsigned(ps2_code)=J_6_SCANCODE) else
                4 when(unsigned(ps2_code)=J_0_SCANCODE) else
                5; 
----------------------------------------------------------
-- Answer to the keyboard scan                          --
--                                                      --
-- Row is what the CPU reads on PA: $FF when no key is  --
-- pressed in the selected columns. Several columns can --
-- be selected at the same time (KERNAL first test).    --
-- Row is ready one Clk cycle after Column.             --
----------------------------------------------------------
process(Clk)
variable Row_Out : unsigned(7 downto 0);
begin
  if rising_edge(Clk) then
    if (Rst_n=nACTIF) then
	  Row_Out := (others=>'1');
    --
    else
      -- The key answers if its column is one of those driven low
      if((unsigned(Column) or Col_Int(7 downto 0)) /= "11111111") then
        Row_Out := Row_Int;
      --
      else
        Row_Out := (others=>'1');
      end if;
    
      -- The modifiers are added to the key. Each one answers only when its own
      -- column is driven low, whatever the column of the key
      -- Left SHIFT, or SHIFT added for the up and left arrows: PB3, PA1
      if((L_SHIFT or Auto_Shift) and Column(3)=INACTIF) then
        Row_Out(1) := INACTIF;
      end if;
    
      -- Right SHIFT: PB4, PA6
      if(R_SHIFT and Column(4)=INACTIF) then
        Row_Out(6) := INACTIF;
      end if;
    
      -- CTRL: PB2, PA0
      if(L_CTRL and Column(2)=INACTIF) then
        Row_Out(0) := INACTIF;
      end if;
    
      -- C= (left ALT): PB5, PA0
      if(L_ALT and Column(5)=INACTIF) then
        Row_Out(0) := INACTIF;
      end if;     
    end if;  
    Row <= std_logic_vector(Row_Out);
  end if;
end process;

----------------------------------------------------------
-- Reverse scan of the matrix                           --
--                                                      --
-- Some games (Donkey Kong) scan the keyboard the other --
-- way: they drive the rows (PA) low and read the       --
-- columns (PB). The matrix works in both directions.   --
-- Col_Out is $FF when no key is pressed in the rows    --
-- driven low. The KERNAL never drives the rows.        --
-- Col_Out is ready one Clk cycle after Row_Sel.        --
----------------------------------------------------------
process(Clk)
variable Col_V : unsigned(7 downto 0);
begin
  if rising_edge(Clk) then
    Col_V := (others=>'1');
    -- The key answers if its row is one of those driven low
    if((unsigned(Row_Sel) or Row_Int) /= "11111111") then
      Col_V := Col_Int(7 downto 0);
    end if;
    -- Left SHIFT, or SHIFT added for the up and left arrows: PA1, PB3
    if((L_SHIFT or Auto_Shift) and Row_Sel(1)=INACTIF) then
      Col_V(3) := INACTIF;
    end if;
    -- Right SHIFT: PA6, PB4
    if(R_SHIFT and Row_Sel(6)=INACTIF) then
      Col_V(4) := INACTIF;
    end if;
    -- CTRL: PA0, PB2
    if(L_CTRL and Row_Sel(0)=INACTIF) then
      Col_V(2) := INACTIF;
    end if;
    -- C= (left ALT): PA0, PB5
    if(L_ALT and Row_Sel(0)=INACTIF) then
      Col_V(5) := INACTIF;
    end if;
    Col_Out <= std_logic_vector(Col_V);
  end if;
end process;

-- Position of Key in the matrix: Row_Int gives its row (PA), Col_Int its column (PB).
-- The up and left arrows are at the end of the lines PB3 and PB2 of Col_Int.
-- The PS/2 codes are those of an AZERTY keyboard. A code that is not in the tables
-- gives no key. To change a key, change its code in both tables.
--
-- Row
--         Column           PB7          PB6          PB5          PB4          PB3          PB2          PB1          PB0
--            Key           2            Q            C=           SPACE        STOP         CTRL         <-           1
Row_Int <= "11111110" when (Key=x"1E" or Key=x"1C" or Key=x"11" or Key=x"29" or Key=x"76" or Key=x"14" or Key=x"0E" or Key=x"16") else   -- PA0
           -- Key           4            E            S            Z            LSHIFT       A            W            3
           "11111101" when (Key=x"25" or Key=x"24" or Key=x"1B" or Key=x"1D" or Key=x"12" or Key=x"15" or Key=x"1A" or Key=x"26") else   -- PA1
           -- Key           6            T            F            C            X            D            R            5
           "11111011" when (Key=x"36" or Key=x"2C" or Key=x"2B" or Key=x"21" or Key=x"22" or Key=x"23" or Key=x"2D" or Key=x"2E") else   -- PA2
           -- Key           8            U            H            B            V            G            Y            7
           "11110111" when (Key=x"3E" or Key=x"3C" or Key=x"33" or Key=x"32" or Key=x"2A" or Key=x"34" or Key=x"35" or Key=x"3D") else   -- PA3
           -- Key           0            O            K            M            N            J            I            9
           "11101111" when (Key=x"45" or Key=x"44" or Key=x"42" or Key=x"4C" or Key=x"31" or Key=x"3B" or Key=x"43" or Key=x"46") else   -- PA4
           -- Key           -            @            :            .            ,            L            P            +
           "11011111" when (Key=x"4E" or Key=x"52" or Key=x"49" or Key=x"61" or Key=x"3A" or Key=x"4B" or Key=x"4D" or Key=x"79") else   -- PA5
           -- Key           HOME         ^            =            RSHIFT       /            ;            *            POUND
           "10111111" when (Key=x"6C" or Key=x"54" or Key=x"55" or Key=x"59" or Key=x"4A" or Key=x"41" or Key=x"5D" or Key=x"5B") else   -- PA6
           -- Key           F7           F5           F3           F1           CRSR D       CRSR D up    CRSR R       CRSR R left  RETURN       DEL
           "01111111" when (Key=x"83" or Key=x"03" or Key=x"04" or Key=x"05" or Key=x"72" or Key=x"75" or Key=x"74" or Key=x"6B" or Key=x"5A" or Key=x"66") else   -- PA7
           -- Nothing
           "11111111";

-- Column
--                          Row 0        Row 1        Row 2        Row 3        Row 4        Row 5        Row 6        Row 7
Col_Int <= "101111111" when (Key=x"1E" or Key=x"25" or Key=x"36" or Key=x"3E" or Key=x"45" or Key=x"4E" or Key=x"6C" or Key=x"83") else  -- PB7
           "110111111" when (Key=x"1C" or Key=x"24" or Key=x"2C" or Key=x"3C" or Key=x"44" or Key=x"52" or Key=x"54" or Key=x"03") else  -- PB6
           "111011111" when (Key=x"11" or Key=x"1B" or Key=x"2B" or Key=x"33" or Key=x"42" or Key=x"49" or Key=x"55" or Key=x"04") else  -- PB5
           "111101111" when (Key=x"29" or Key=x"1D" or Key=x"21" or Key=x"32" or Key=x"4C" or Key=x"61" or Key=x"59" or Key=x"05") else  -- PB4
           "111110111" when (Key=x"76" or Key=x"12" or Key=x"22" or Key=x"2A" or Key=x"31" or Key=x"3A" or Key=x"4A" or Key=x"72" or Key=x"75") else  -- PB3
           "111111011" when (Key=x"14" or Key=x"15" or Key=x"23" or Key=x"34" or Key=x"3B" or Key=x"4B" or Key=x"41" or Key=x"74" or Key=x"6B") else  -- PB2
           "111111101" when (Key=x"0E" or Key=x"1A" or Key=x"2D" or Key=x"35" or Key=x"43" or Key=x"4D" or Key=x"5D" or Key=x"5A") else  -- PB1
           "111111110" when (Key=x"16" or Key=x"26" or Key=x"2E" or Key=x"3D" or Key=x"46" or Key=x"79" or Key=x"5B" or Key=x"66") else  -- PB0
           "111111111";
  
end Behavioral;
