module i2c_master (
    input  logic       clk,     // system clock
    input  logic       rst,     // active-high synchronous reset
    input  logic       cyc_i,   // bus cycle valid
    input  logic       stb_i,   // bus strobe
    input  logic       we_i,    // 1 = write, 0 = read
    input  logic [2:0] adr_i,   // register address
    input  logic [7:0] dat_i,   // write data
    output logic [7:0] dat_o,   // read data
    output logic       ack_o,   // bus acknowledge
    output logic       inta_o,  // interrupt request
    input  logic       scl_i,   // I2C clock line as seen on the bus
    output logic       scl_o,   // 0 = this device pulls the clock line low, 1 = released
    input  logic       sda_i,   // I2C data line as seen on the bus
    output logic       sda_o    // 0 = this device pulls the data line low, 1 = released
);

  typedef enum logic [2:0] {S_IDLE, S_START, S_BIT, S_ACK, S_STOP} st_t;

  st_t         st, st_nx;
  logic [15:0] prer;
  logic [7:0]  ctr;
  logic [7:0]  txr, rxr, shreg;
  logic        rxack, al, tip, ifr, busy_bus;
  logic        c_wr, c_rd, c_sto, c_ack;
  logic [1:0]  qtr;
  logic [2:0]  bitcnt;
  logic [15:0] cnt;
  logic        prev_scl, prev_sda;
  logic        held;

  logic       eng_idle, hold, tick, start_seen, stop_seen, al_evt, done;
  logic       acc, accept, cmd_rw;
  logic [7:0] rd_mux;
  logic       scl_n, sda_n;

  always_comb begin
    eng_idle   = (st == S_IDLE);
    hold       = !eng_idle && (qtr == 2'd1) && !scl_i;
    tick       = !eng_idle && !hold && (cnt == prer);
    start_seen = scl_i && prev_scl && prev_sda && !sda_i;
    stop_seen  = scl_i && prev_scl && !prev_sda && sda_i;

    al_evt = (!eng_idle && (st != S_STOP) && stop_seen)
          || (st == S_BIT && c_wr && (qtr == 2'd2) && shreg[7] && !sda_i)
          || (st == S_ACK && !c_wr && (qtr == 2'd2) && c_ack && !sda_i);

    st_nx = st;
    done  = 1'b0;
    if (tick && (qtr == 2'd3)) begin
      case (st)
        S_START: begin
          if (c_wr || c_rd) st_nx = S_BIT;
          else if (c_sto)   st_nx = S_STOP;
          else begin st_nx = S_IDLE; done = 1'b1; end
        end
        S_BIT: begin
          if (bitcnt == 3'd0) st_nx = S_ACK;
        end
        S_ACK: begin
          if (c_sto) st_nx = S_STOP;
          else begin st_nx = S_IDLE; done = 1'b1; end
        end
        S_STOP: begin
          st_nx = S_IDLE; done = 1'b1;
        end
        default: st_nx = S_IDLE;
      endcase
    end

    scl_n = 1'b1;
    sda_n = 1'b1;
    case (st)
      S_START: begin
        scl_n = (qtr == 2'd1) || (qtr == 2'd2);
        sda_n = (qtr < 2'd2);
      end
      S_BIT: begin
        scl_n = (qtr == 2'd1) || (qtr == 2'd2);
        sda_n = c_wr ? shreg[7] : 1'b1;
      end
      S_ACK: begin
        scl_n = (qtr == 2'd1) || (qtr == 2'd2);
        sda_n = c_wr ? 1'b1 : c_ack;
      end
      S_STOP: begin
        scl_n = (qtr != 2'd0);
        sda_n = (qtr >= 2'd2);
      end
      default: begin
        scl_n = ~held;
        sda_n = 1'b1;
      end
    endcase
    scl_o  = scl_n;
    sda_o  = sda_n;
    inta_o = ifr && ctr[6];

    case (adr_i)
      3'd0:    rd_mux = prer[7:0];
      3'd1:    rd_mux = prer[15:8];
      3'd2:    rd_mux = ctr;
      3'd3:    rd_mux = rxr;
      3'd4:    rd_mux = {rxack, busy_bus, al, 3'b000, tip, ifr};
      default: rd_mux = 8'h00;
    endcase

    acc    = cyc_i && stb_i && !ack_o;
    cmd_rw = dat_i[5] | dat_i[4];
    accept = acc && we_i && (adr_i == 3'd4) && ctr[7] && eng_idle
          && (dat_i[5] | dat_i[4] | dat_i[6]);
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      st        <= S_IDLE;
      held      <= 1'b0;
      qtr       <= 2'd0;
      cnt       <= 16'd0;
      bitcnt    <= 3'd0;
      shreg     <= 8'h00;
      c_wr      <= 1'b0;
      c_rd      <= 1'b0;
      c_sto     <= 1'b0;
      c_ack     <= 1'b0;
      prer      <= 16'hFFFF;
      ctr       <= 8'h00;
      txr       <= 8'h00;
      rxr       <= 8'h00;
      rxack     <= 1'b0;
      al        <= 1'b0;
      tip       <= 1'b0;
      ifr       <= 1'b0;
      busy_bus  <= 1'b0;
      prev_scl  <= 1'b1;
      prev_sda  <= 1'b1;
      ack_o     <= 1'b0;
      dat_o     <= 8'h00;
    end else begin
      prev_scl <= scl_i;
      prev_sda <= sda_i;
      ack_o    <= acc;
      if (acc) dat_o <= rd_mux;

      if (start_seen)     busy_bus <= 1'b1;
      else if (stop_seen) busy_bus <= 1'b0;

      if (eng_idle || tick || hold) cnt <= 16'd0;
      else                          cnt <= cnt + 16'd1;

      // Register writes (bus side)
      if (acc && we_i) begin
        case (adr_i)
          3'd0: prer[7:0]  <= dat_i;
          3'd1: prer[15:8] <= dat_i;
          3'd2: ctr        <= {dat_i[7:6], 6'b000000};
          3'd3: txr        <= dat_i;
          3'd4: if (dat_i[0]) ifr <= 1'b0;
          default: ;
        endcase
      end

      // Command acceptance
      if (accept) begin
        c_wr   <= dat_i[4];
        c_rd   <= dat_i[5];
        c_sto  <= dat_i[6];
        c_ack  <= dat_i[3];
        bitcnt <= 3'd7;
        qtr    <= 2'd0;
        shreg  <= txr;
        st     <= dat_i[7] ? S_START : (cmd_rw ? S_BIT : S_STOP);
        if (dat_i[7]) al <= 1'b0;
        tip    <= cmd_rw;
      end

      // Engine
      if (al_evt) begin
        st  <= S_IDLE;
        held <= 1'b0;
        qtr <= 2'd0;
        al  <= 1'b1;
        tip <= 1'b0;
        ifr <= 1'b1;
      end else if (tick) begin
        st  <= st_nx;
        qtr <= qtr + 2'd1;
        if (st == S_BIT) begin
          if (qtr == 2'd2 && !c_wr) shreg <= {shreg[6:0], sda_i};
          if (qtr == 2'd3) begin
            if (c_wr) shreg <= {shreg[6:0], 1'b0};
            bitcnt <= bitcnt - 3'd1;
          end
        end
        if (st == S_ACK && qtr == 2'd2 && c_wr) rxack <= sda_i;
        if (done) begin
          held <= (st != S_STOP);
          ifr <= 1'b1;
          tip <= 1'b0;
          if (c_rd) rxr <= shreg;
        end
      end
    end
  end

endmodule
