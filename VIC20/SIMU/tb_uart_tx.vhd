--------------------------------------------------------------------------------
-- Test bench : tb_uart_tx
--
-- Function:
--   Test bench of the serial transmitter TxUnit. The bench plays the CPU side
--   (Load, Qin, TDRE) and a host model decodes TX. Every edge of TX is compared
--   with its theoretical position, counted from the falling edge of the start
--   bit.
--
--   Expected behaviour of the module:
--     Load  one-clock pulse, Qin valid during this clock only
--     TDRE  1 = ready; 0 at the latest 2 clocks after Load, until the end of the
--           character; a Load while TDRE = 0 is ignored
--     TX    1 when idle; 1 start, 8 data LSB first, 1 or 2 stop bits
--
--   Tests:
--      1 PATTERNS      55 AA 01 80 00 FF C5: bit order
--      2 BACK_TO_BACK  32 characters, Load as soon as TDRE = 1
--      3 BIT_TIMING    result of the measurements made during tests 1 and 2:
--                      rate error (1 % at most), stop length, Load to start delay
--      4 QIN_CHANGE    Qin changes just after Load: no effect
--      5 LOAD_BUSY     Load during a character: no effect
--      6 RESET         reset in the middle of a character
--
--   Every check prints PASS or FAIL, INFO lines give measurements. The
--   simulation stops by itself.
--   BAUD: rate of the line in bit/s, given to the module through its generic
--   BAUDRATE. RUN_TEST: 0 = all the tests, 1 to 6 = one test.
--   (3 needs the measurements of 1 and 2, it plays them too).
--------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;

entity tb_uart_tx is
  generic ( BAUD     : integer := 115200;
            RUN_TEST : integer := 0 );
end tb_uart_tx;

architecture sim of tb_uart_tx is

  constant T_CLK : time := 20 ns;                 -- 50 MHz
  constant T_Bit : time := 1 sec / BAUD;          -- 8.68 us at 115200 bit/s

  type t_test is (WAITING, PATTERNS, BACK_TO_BACK, BIT_TIMING, QIN_CHANGE, LOAD_BUSY,
                  RESET, FINISHED);
  type t_bit_name is (IDLE, START, D0, D1, D2, D3, D4, D5, D6, D7, STOP);
  type t_bytes is array (natural range <>) of std_logic_vector(7 downto 0);

  -- What the bench is doing (to be read in the wave window)
  signal Test       : t_test     := WAITING;
  signal Bit_Name   : t_bit_name := IDLE;         -- bit being decoded by the host

  -- Module under test
  signal Clk        : std_logic := '0';
  signal Rst_n      : std_logic := '0';
  signal Load       : std_logic := '0';
  signal Qin        : std_logic_vector(7 downto 0) := x"00";
  signal TX         : std_logic;
  signal TDRE       : std_logic;

  -- Host side: characters decoded since the last Clear
  signal Clear      : boolean := false;
  signal Nb_Code    : integer := 0;
  signal Got        : t_bytes(0 to 63) := (others => x"00");
  signal Bad_Frame  : boolean := false;           -- start or stop bit wrong
  signal Bad_Edge   : boolean := false;           -- TX changed far from a bit boundary
  signal Bad_Rate   : boolean := false;           -- rate error over 1 %
  signal Worst_Rate : integer := 0;               -- largest rate error seen, in 1/1000 %
  signal Min_Stop   : integer := 9999;            -- shortest stop + idle time, in % of a bit
  signal Load_Time  : time := 0 ns;
  signal Max_Delay  : time := 0 ns;               -- longest Load to start bit delay
  signal Running    : boolean := true;

begin

  Clk <= not Clk after T_CLK/2 when Running else '0';

  -- *** Adapt this instance if the ports or the generic of the module are different ***
  UUT : entity work.TxUnit
    generic map ( BAUDRATE => BAUD )              -- in bit/s
    port map ( Clk      => Clk,
               Rst_n    => Rst_n,
               Load     => Load,
               Qin      => Qin,
               TX       => TX,
               TDRE     => TDRE );

  ------------------------------------------------------------------------------
  -- Host side: decodes TX at the center of the bits
  ------------------------------------------------------------------------------
  process
    variable T0, Last_End : time := 0 ns;
    variable b      : std_logic_vector(7 downto 0);
    variable Ok     : boolean;
  begin
    wait until falling_edge(TX) or Clear;
    if Clear then
      Nb_Code <= 0; Bad_Frame <= false; Last_End := 0 ns;
      wait until not Clear;
    else
      T0 := now; Bit_Name <= START;
      if (Last_End/=0 ns and (T0-Last_End)<10*T_Bit) then
        Min_Stop <= minimum(Min_Stop, (T0-Last_End) / (T_Bit/100));
      end if;
      if (T0-Load_Time>Max_Delay) then
        Max_Delay <= T0 - Load_Time;
      end if;
      wait for T_Bit/2;
      Ok := TX='0';
      for i in 0 to 7 loop
        wait for T0 + (i+1)*T_Bit - now; Bit_Name <= t_bit_name'val(i+2);
        wait for T_Bit/2; b(i) := TX;
      end loop;
      wait for T0 + 9*T_Bit - now; Bit_Name <= STOP; Last_End := now;
      wait for T_Bit/2;
      Ok := Ok and TX='1';
      Bad_Frame <= Bad_Frame or not Ok;
      if (Nb_Code<=Got'high) then
        Got(Nb_Code) <= b;
      end if;
      Nb_Code <= Nb_Code + 1;
      Bit_Name <= IDLE;
    end if;
  end process;

  ------------------------------------------------------------------------------
  -- Position of the edges of TX inside a character
  ------------------------------------------------------------------------------
  process
    variable T0, d, Err : time;
    variable n, e : integer;
  begin
    wait until falling_edge(TX);
    T0 := now;
    loop
      wait on TX for T0 + 9*T_Bit + T_Bit/2 - now;
      exit when not TX'event;
      d := now - T0;
      n := (d + T_Bit/2) / T_Bit;                 -- nearest bit boundary
      Err := abs(d - n*T_Bit);
      if (n=0 or Err>T_Bit/8) then
        Bad_Edge <= true;
      else
        -- One clock of quantization is not a rate error
        if (Err>T_CLK) then
          e := (Err / 1 ps) / (n * (T_Bit / 100000 / 1 ps));
          Worst_Rate <= maximum(Worst_Rate, e);
          if (e>1000) then
            Bad_Rate <= true;
          end if;
        end if;
      end if;
    end loop;
  end process;

  ------------------------------------------------------------------------------
  -- CPU side
  ------------------------------------------------------------------------------
  process
    variable Nb_Fail, Nb_Pass : integer := 0;
    variable Seed  : unsigned(31 downto 0) := x"5678ABCD";
    variable List  : t_bytes(0 to 63);
    variable Tdre_Late, Time_Out : boolean := false;

    procedure print(s : string) is
      variable l : line;
    begin
      write(l, s); writeline(output, l);
    end procedure;

    procedure check(ok : boolean; s : string) is
    begin
      if ok then
        Nb_Pass := Nb_Pass + 1; print("PASS  " & t_test'image(Test) & " : " & s);
      else
        Nb_Fail := Nb_Fail + 1; print("FAIL  " & t_test'image(Test) & " : " & s);
      end if;
    end procedure;

    impure function rnd(n : positive) return integer is
    begin
      Seed := resize(Seed * 1664525, 32) + 1013904223;
      return to_integer(Seed(30 downto 12)) mod n;
    end function;

    procedure begin_check is
    begin
      Clear <= true; wait for 100 ns; Clear <= false; wait for 100 ns;
    end procedure;

    -- Waits for TDRE = 1, 14 bits at most
    procedure wait_ready is
    begin
      if (TDRE/='1') then
        wait until TDRE='1' for 14*T_Bit;
      end if;
      if (TDRE/='1') then
        Time_Out := true;
      end if;
    end procedure;

    -- One-clock Load, Qin valid during this clock only. The inputs change just
    -- after the rising edge of Clk, as the outputs of a flip-flop.
    procedure write_char(b : std_logic_vector(7 downto 0)) is
    begin
      wait until rising_edge(Clk);
      Load <= '1' after 1 ns; Qin <= b after 1 ns;
      wait until rising_edge(Clk);                -- Load is seen by the module here
      Load_Time <= now;
      Load <= '0' after 1 ns; Qin <= not b after 1 ns;
      wait until rising_edge(Clk); wait until rising_edge(Clk);
      wait for 1 ns;
      if (TDRE/='0') then
        Tdre_Late := true;
      end if;
    end procedure;

    procedure check_list(n : integer; s : string) is
      variable Ok : boolean;
    begin
      wait_ready;
      wait for 3*T_Bit;
      Ok := Nb_Code=n and not Bad_Frame;
      for i in 0 to n-1 loop
        Ok := Ok and Got(i)=List(i);
      end loop;
      check(Ok, s & ", " & integer'image(Nb_Code) & " of " & integer'image(n) & " decoded");
      if (not Ok) then
        for i in 0 to n-1 loop
          if (i>=Nb_Code or Got(i)/=List(i)) then
            print("INFO  first difference: character " & integer'image(i) & ", loaded " & to_hstring(List(i)) &
                  ", decoded " & to_hstring(Got(i)));
            exit;
          end if;
        end loop;
        if Bad_Frame then
          print("INFO  wrong start or stop bit");
        end if;
      end if;
    end procedure;

    impure function selected(n : integer) return boolean is
    begin
      return RUN_TEST=0 or RUN_TEST=n;
    end function;

  begin
    wait for 200 ns; wait until falling_edge(Clk);
    Rst_n <= '1'; wait for 1 us;
    check(TX='1' and TDRE='1', "TX = 1 and TDRE = 1 after the reset");
    begin_check;

    if (selected(1) or selected(3)) then
      Test <= PATTERNS; begin_check;
      List(0 to 6) := (x"55", x"AA", x"01", x"80", x"00", x"FF", x"C5");
      for i in 0 to 6 loop
        wait_ready; wait for 2*T_Bit + rnd(9000) * 1 ns; write_char(List(i));
      end loop;
      check_list(7, "bit order");
    end if;

    if (selected(2) or selected(3)) then
      Test <= BACK_TO_BACK; begin_check;
      for i in 0 to 31 loop
        List(i) := std_logic_vector(to_unsigned(rnd(256), 8));
        wait_ready; write_char(List(i));
      end loop;
      check_list(32, "Load as soon as TDRE = 1");
    end if;

    if selected(3) then
      Test <= BIT_TIMING; wait for 1 ns;
      check(not Bad_Edge, "TX changes only between two bits");
      check(not Bad_Rate, "rate error " & integer'image(Worst_Rate/1000) & "." &
            integer'image((Worst_Rate mod 1000)/100) & integer'image((Worst_Rate mod 100)/10) & " %");
      check(Min_Stop>=98 and Min_Stop/=9999, "at least 1 stop bit before the next start: " &
            integer'image(Min_Stop) & " % of a bit");
      check(Max_Delay<=T_Bit, "Load to start bit: " & integer'image(Max_Delay / T_CLK) & " clock(s) at most");
      check(not Tdre_Late, "TDRE = 0 at the latest 2 clocks after Load");
      check(not Time_Out, "TDRE comes back to 1");
    end if;

    if selected(4) then
      Test <= QIN_CHANGE; begin_check;
      List(0) := x"4E"; wait_ready; write_char(List(0));
      for i in 0 to 9 loop
        Qin <= std_logic_vector(to_unsigned(rnd(256), 8)); wait for T_Bit;
      end loop;
      check_list(1, "Qin read only with Load");
    end if;

    if selected(5) then
      Test <= LOAD_BUSY; begin_check;
      List(0) := x"9D"; wait_ready; write_char(List(0));
      wait for 3*T_Bit; write_char(x"62");
      wait for 3*T_Bit; write_char(x"00");
      check_list(1, "Load ignored while TDRE = 0");
      wait for 12*T_Bit;
      check(Nb_Code=1, "no extra character");
    end if;

    if selected(6) then
      Test <= RESET; begin_check;
      wait_ready; write_char(x"00"); wait for 4*T_Bit;
      wait until falling_edge(Clk); Rst_n <= '0';
      wait for 200 ns;
      check(TX='1' and TDRE='1', "TX = 1 and TDRE = 1 during the reset");
      wait until falling_edge(Clk); Rst_n <= '1';
      wait for 14*T_Bit; begin_check;
      List(0) := x"B4"; write_char(List(0));
      check_list(1, "character after the reset");
    end if;

    Test <= FINISHED;
    print("tb_uart_tx: " & integer'image(Nb_Pass) & " PASS, " & integer'image(Nb_Fail) & " FAIL");
    Running <= false;
    wait;
  end process;

end sim;
