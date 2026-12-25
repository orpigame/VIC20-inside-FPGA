--------------------------------------------------------------------------------
-- Test bench : tb_uart_rx
--
-- Function:
--   Test bench of the serial receiver RxUnit. A host model sends characters on
--   RX (1 start, 8 data LSB first, STOP_BITS stop, no parity) with exact, wrong or noisy
--   timings, and the bench checks what the module gives to the CPU side.
--
--   Expected behaviour of the module:
--     RDRF  rises once per character received (one clock is enough) and is back
--           to 0 before the end of the next character
--     Qout  valid while RDRF = 1
--     ORFE  0 while RDRF = 1 for a good character; set, at least one clock, for
--           a character whose stop bit is 0
--     The module is ready for a new start bit from the center of the last stop bit.
--
--   Tests:
--      1 PATTERNS      55 AA 01 80 00 FF C5: bit order
--      2 BACK_TO_BACK  32 characters, no pause after the last stop bit
--      3 RANDOM_GAPS   16 characters, any phase between RX and Clk
--      4 HOST_SPEED    host slower and faster than the nominal rate: the largest
--                      error accepted must be 3 % at least (theory: about 5 %)
--      5 SAMPLE_POINT  position of the sampling inside the bits D0 and D7, for
--                      many phases: must stay between 40 % and 60 % of the bit
--      6 START_GLITCH  low pulses up to 35 % of a bit: no character
--      7 DATA_NOISE    short spikes at 15 % and 85 % of each bit: no effect
--      8 BAD_STOP      stop bit at 0: ORFE, and the next character is received
--      9 LINE_BREAK    RX low during 3 characters, then a good character
--     10 RESET         reset in the middle of a character
--
--   Every check prints PASS or FAIL, INFO lines give measurements. The
--   simulation stops by itself.
--   STOP_BITS: 1 (strictest, a module that passes also accepts 2) or 2.
--   BAUD: rate of the line in bit/s, given to the module through its generic
--   BAUDRATE. RUN_TEST: 0 = all the tests, 1 to 10 = one test.
--------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;

entity tb_uart_rx is
  generic ( BAUD      : integer := 115200;
            STOP_BITS : integer := 2;             -- 1 or 2, sent by the host
            RUN_TEST  : integer := 0 );
end tb_uart_rx;

architecture sim of tb_uart_rx is

  constant T_CLK : time := 20 ns;                 -- 50 MHz
  constant T_BIT : time := 1 sec / BAUD;          -- 8.68 us at 115200 bit/s

  type t_test is (WAITING, PATTERNS, BACK_TO_BACK, RANDOM_GAPS, HOST_SPEED, SAMPLE_POINT,
                  START_GLITCH, DATA_NOISE, BAD_STOP, LINE_BREAK, RESET, FINISHED);
  type t_bit_name is (IDLE, START, D0, D1, D2, D3, D4, D5, D6, D7, STOP);
  type t_bytes is array (natural range <>) of std_logic_vector(7 downto 0);

  -- What the bench is doing (to be read in the wave window)
  signal Test      : t_test     := WAITING;
  signal Bit_Name  : t_bit_name := IDLE;
  signal Sent_Code : std_logic_vector(7 downto 0) := x"00";

  -- Module under test
  signal Clk       : std_logic := '0';
  signal Rst_n     : std_logic := '0';
  signal RX        : std_logic := '1';
  signal ORFE      : std_logic;
  signal RDRF      : std_logic;
  signal Qout      : std_logic_vector(7 downto 0);

  -- Characters received since the last Clear
  signal Clear     : std_logic := '0';
  signal Nb_Code   : integer := 0;
  signal Got       : t_bytes(0 to 63) := (others => x"00");
  signal Got_Error : std_logic := '0';            -- ORFE = 1 together with RDRF
  signal ORFE_Seen : std_logic := '0';            -- ORFE = 1 at any time
  signal Running   : boolean := true;

begin

  Clk <= not Clk after T_CLK/2 when Running else '0';

  -- *** Adapt this instance if the ports or the generic of the module are different ***
  UUT : entity work.RxUnit
    generic map ( BAUDRATE => BAUD )              -- in bit/s
    port map ( Clk      => Clk,
               Rst_n    => Rst_n,
               RX       => RX,
               ORFE     => ORFE,
               RDRF     => RDRF,
               Qout     => Qout );

  ------------------------------------------------------------------------------
  -- CPU side: stores each character on the rising edge of RDRF
  ------------------------------------------------------------------------------
  process(Clk)
    variable Last : std_logic := '0';
  begin
    if rising_edge(Clk) then
      if (Clear='1') then
        Nb_Code <= 0; Got_Error <= '0'; ORFE_Seen <= '0';
      else
        if (ORFE='1') then
          ORFE_Seen <= '1';
        end if;
        if (RDRF='1' and Last='0') then
          if (Nb_Code<=Got'high) then
            Got(Nb_Code) <= Qout;
          end if;
          Nb_Code <= Nb_Code + 1;
          if (ORFE/='0') then
            Got_Error <= '1';
          end if;
        end if;
      end if;
      Last := RDRF;
    end if;
  end process;

  ------------------------------------------------------------------------------
  -- Host side
  ------------------------------------------------------------------------------
  process
    variable Nb_Fail, Nb_Pass : integer := 0;
    variable Seed    : unsigned(31 downto 0) := x"1234ABCD";
    variable List    : t_bytes(0 to 63);
    variable Good    : boolean;
    variable Limit_Slow, Limit_Fast : integer;
    variable Min_0, Max_0, Min_7, Max_7 : integer;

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

    -- Pseudo-random number, 0 to n-1
    impure function rnd(n : positive) return integer is
    begin
      Seed := resize(Seed * 1664525, 32) + 1013904223;
      return to_integer(Seed(30 downto 12)) mod n;
    end function;

    procedure begin_check is
    begin
      wait until falling_edge(Clk); Clear <= '1';
      wait until falling_edge(Clk); Clear <= '0';
      wait for rnd(50) * 1 ns;                    -- any phase between RX and Clk
    end procedure;

    -- One character. Noise: spikes near the bit edges. Point: when it is not 0,
    -- the bits D0 and D7 are 1 only until Point % of the bit, then 0.
    procedure send(b : std_logic_vector(7 downto 0); T : time := T_BIT; Stop_Bit : std_logic := '1';
                   Noise : boolean := false; Point : integer := 0) is
      variable f : std_logic_vector(9 downto 0);
    begin
      f := Stop_Bit & b & '0';
      Sent_Code <= b;
      for i in 0 to 9 loop
        Bit_Name <= t_bit_name'val(i+1);
        RX <= f(i);
        if (Noise and i>0 and i<9) then
          wait for T * 15 / 100; RX <= not f(i);
          wait for T / 40;       RX <= f(i);
          wait for T * 70 / 100 - T / 40; RX <= not f(i);
          wait for T / 40;       RX <= f(i);
          wait for T - T * 15 / 100 - T * 70 / 100 - T / 40;
        elsif (Point/=0 and (i=1 or i=8)) then
          RX <= '1'; wait for T * Point / 100;
          RX <= '0'; wait for T - T * Point / 100;
        else
          wait for T;
        end if;
      end loop;
      RX <= '1';
      if (STOP_BITS=2) then                       -- second stop bit, always 1
        wait for T;
      end if;
      Bit_Name <= IDLE;
    end procedure;

    -- n characters of List received, in order, without error
    impure function received(n : integer) return boolean is
    begin
      if (Nb_Code/=n or Got_Error/='0') then
        return false;
      end if;
      for i in 0 to n-1 loop
        if (Got(i)/=List(i)) then
          return false;
        end if;
      end loop;
      return true;
    end function;

    procedure check_list(n : integer; s : string) is
    begin
      wait for T_BIT;
      check(received(n), s & ", " & integer'image(Nb_Code) & " of " & integer'image(n) & " received");
      if (not received(n)) then
        for i in 0 to n-1 loop
          if (i>=Nb_Code or Got(i)/=List(i)) then
            print("INFO  first difference: character " & integer'image(i) & ", sent " & to_hstring(List(i)) &
                  ", read " & to_hstring(Got(i)));
            exit;
          end if;
        end loop;
        if (Got_Error/='0') then
          print("INFO  ORFE was not 0 with RDRF");
        end if;
      end if;
    end procedure;

    procedure reset_module is
    begin
      RX <= '1'; Rst_n <= '0';
      wait for 200 ns; wait until falling_edge(Clk);
      Rst_n <= '1';
      wait for 2 us;
    end procedure;

    impure function selected(n : integer) return boolean is
    begin
      return RUN_TEST=0 or RUN_TEST=n;
    end function;

  begin
    reset_module;
    check(RDRF='0' and ORFE='0', "RDRF and ORFE at 0 after the reset");

    if selected(1) then
      Test <= PATTERNS; begin_check;
      List(0 to 6) := (x"55", x"AA", x"01", x"80", x"00", x"FF", x"C5");
      for i in 0 to 6 loop
        send(List(i)); wait for 2 * T_BIT;
      end loop;
      check_list(7, "bit order");
    end if;

    if selected(2) then
      Test <= BACK_TO_BACK; begin_check;
      for i in 0 to 31 loop
        List(i) := std_logic_vector(to_unsigned(rnd(256), 8)); send(List(i));
      end loop;
      check_list(32, integer'image(STOP_BITS) & " stop bit(s), no pause");
    end if;

    if selected(3) then
      Test <= RANDOM_GAPS; begin_check;
      for i in 0 to 15 loop
        List(i) := std_logic_vector(to_unsigned(rnd(256), 8)); send(List(i)); wait for rnd(20000) * 1 ns;
      end loop;
      check_list(16, "random pauses");
    end if;

    if selected(4) then
      Test <= HOST_SPEED; Limit_Slow := 0; Limit_Fast := 0;
      List(0 to 3) := (x"55", x"00", x"FF", x"96");
      for Sign in 0 to 1 loop
        for e in 1 to 8 loop                      -- error of the host, in %
          begin_check;
          for i in 0 to 3 loop
            if (Sign=0) then send(List(i), T_BIT * (100+e) / 100);
            else             send(List(i), T_BIT * (100-e) / 100);
            end if;
          end loop;
          wait for 12 * T_BIT;
          exit when not received(4);
          if (Sign=0) then Limit_Slow := e; else Limit_Fast := e; end if;
        end loop;
        wait for 12 * T_BIT;
      end loop;
      check(Limit_Slow>=3, "bits longer, accepted up to +" & integer'image(Limit_Slow) & " %");
      check(Limit_Fast>=3, "bits shorter, accepted up to -" & integer'image(Limit_Fast) & " %");
    end if;

    if selected(5) then
      Test <= SAMPLE_POINT;
      Min_0 := 100; Max_0 := 0; Min_7 := 100; Max_7 := 0; Good := true;
      for Phase in 1 to 3 loop
        for p in 25 to 75 loop
          begin_check;
          wait for rnd(9000) * 1 ns;
          send(x"00", Point => p); wait for T_BIT;
          Good := Good and Nb_Code=1;
          -- 1 read: the sampling is before p %; 0 read: it is after
          if (Got(0)(0)='1') then Min_0 := minimum(Min_0, p); else Max_0 := maximum(Max_0, p); end if;
          if (Got(0)(7)='1') then Min_7 := minimum(Min_7, p); else Max_7 := maximum(Max_7, p); end if;
        end loop;
      end loop;
      check(Good, "one character per frame");
      -- Min = smallest p where 1 was read, Max = largest p where 0 was read
      check(Min_0>=40 and Max_0<=60, "D0 sampled between " & integer'image(minimum(Min_0, Max_0)) & " and " &
            integer'image(maximum(Min_0, Max_0)) & " % of the bit");
      check(Min_7>=40 and Max_7<=60, "D7 sampled between " & integer'image(minimum(Min_7, Max_7)) & " and " &
            integer'image(maximum(Min_7, Max_7)) & " % of the bit");
    end if;

    if selected(6) then
      Test <= START_GLITCH; begin_check;
      for i in 0 to 3 loop
        RX <= '0';
        case i is
          when 0      => wait for 30 ns;
          when 1      => wait for T_BIT / 40;
          when 2      => wait for T_BIT * 12 / 100;
          when others => wait for T_BIT * 35 / 100;
        end case;
        RX <= '1'; wait for 11 * T_BIT;
      end loop;
      check(Nb_Code=0 and ORFE_Seen='0', "pulses up to 35 % of a bit ignored, " & integer'image(Nb_Code) & " character(s)");
      begin_check;
      RX <= '0'; wait for T_BIT * 12 / 100; RX <= '1'; wait for T_BIT;
      List(0) := x"3A"; send(List(0));
      check_list(1, "character sent 1 bit after a pulse");
    end if;

    if selected(7) then
      Test <= DATA_NOISE; begin_check;
      List(0 to 3) := (x"55", x"00", x"FF", x"96");
      for i in 0 to 3 loop
        send(List(i), Noise => true); wait for T_BIT;
      end loop;
      check_list(4, "short spikes away from the center");
    end if;

    if selected(8) then
      Test <= BAD_STOP; begin_check;
      send(x"A5", Stop_Bit => '0'); wait for 2 * T_BIT;
      check(ORFE_Seen='1', "ORFE set when the stop bit is 0");
      begin_check;
      List(0) := x"5A"; send(List(0));
      check_list(1, "next character");
    end if;

    if selected(9) then
      Test <= LINE_BREAK; begin_check;
      RX <= '0'; wait for 30 * T_BIT; RX <= '1'; wait for 12 * T_BIT;
      check(ORFE_Seen='1', "ORFE set");
      print("INFO  LINE_BREAK : " & integer'image(Nb_Code) & " RDRF pulse(s) during the break");
      begin_check;
      List(0) := x"69"; send(List(0));
      check_list(1, "character after the break");
    end if;

    if selected(10) then
      Test <= RESET; begin_check;
      RX <= '0'; wait for 4 * T_BIT;              -- start, D0 to D2
      reset_module;
      wait for 12 * T_BIT;
      check(Nb_Code=0 and ORFE_Seen='0', "the cut character is dropped");
      begin_check;
      List(0) := x"B4"; send(List(0));
      check_list(1, "character after the reset");
    end if;

    Test <= FINISHED;
    print("tb_uart_rx: " & integer'image(Nb_Pass) & " PASS, " & integer'image(Nb_Fail) & " FAIL");
    Running <= false;
    wait;
  end process;

end sim;
