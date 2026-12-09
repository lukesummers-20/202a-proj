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

  typedef enum logic [2:0] {
    S_IDLE  = 3'd0,
    S_START = 3'd1,
    S_WBIT  = 3'd2,
    S_WACK  = 3'd3,
    S_RBIT  = 3'd4,
    S_RACK  = 3'd5,
    S_STOP  = 3'd6
  } state_t;

  state_t      st;
  logic [1:0]  qc;          // quarter-phase index within a state
  logic [2:0]  bc;          // bit counter
  logic [7:0]  sh;          // shift register (TX out / RX in)
  logic [15:0] prer;
  logic [7:0]  ctr;
  logic [7:0]  txr;
  logic [7:0]  rxr;
  logic        c_sta, c_sto, c_rd, c_wr, c_ack;
  logic        hold, al, tip, irq, busy, rxack;
  logic        ack_q;
  logic [7:0]  dat_q;
  logic [15:0] cnt;
  logic        scl_prev, sda_prev;

  logic        scl_n, sda_n;
  logic        en, tick, arb_send1, bus_start, bus_stop, bus_stop_ev;
  logic        al_evt, done_evt;
  logic        access, cmd_ok, iack;
  logic [7:0]  rd_val;

  // Output-line generation (function of state only)
  always_comb begin
    scl_n = (qc == 2'd1) || (qc == 2'd2);
    sda_n = 1'b1;
    case (st)
      S_IDLE:  begin scl_n = ~hold; sda_n = ~hold; end
      S_START: sda_n = (qc[1] == 1'b0);
      S_WBIT:  sda_n = sh[7];
      S_WACK:  sda_n = 1'b1;
      S_RBIT:  sda_n = 1'b1;
      S_RACK:  sda_n = c_ack;
      S_STOP:  sda_n = (qc == 2'd2);
      default: begin scl_n = 1'b1; sda_n = 1'b1; end
    endcase
  end

  always_comb begin
    scl_o  = scl_n;
    sda_o  = sda_n;
    ack_o  = ack_q;
    dat_o  = dat_q;
    inta_o = irq & ctr[6];
  end

  // Register read mux
  always_comb begin
    case (adr_i)
      3'd0:    rd_val = prer[7:0];
      3'd1:    rd_val = prer[15:8];
      3'd2:    rd_val = ctr;
      3'd3:    rd_val = rxr;
      3'd4:    rd_val = {rxack, busy, al, 3'b000, tip, irq};
      default: rd_val = 8'h00;
    endcase
  end

  // Control signals
  always_comb begin
    access   = cyc_i & stb_i & ~ack_q;
    cmd_ok   = access & we_i & (adr_i == 3'd4) & ctr[7] &
               (dat_i[6] | dat_i[5] | dat_i[4]) & (st == S_IDLE);
    iack     = access & we_i & (adr_i == 3'd4) & dat_i[0];
    en       = (~scl_n) | scl_i;
    tick     = (st != S_IDLE) & en & (cnt == prer);
    arb_send1 = ((st == S_WBIT) & sh[7]) |
                ((st == S_START) & (qc == 2'd1)) |
                ((st == S_RACK) & c_ack);
    bus_start    = ~sda_i & sda_prev & scl_i & scl_prev;
    bus_stop     = sda_i & ~sda_prev & scl_i & scl_prev;
    bus_stop_ev  = bus_stop & (st != S_IDLE) & (st != S_STOP);
    al_evt   = (st != S_IDLE) &
               ((arb_send1 & scl_n & scl_i & ~sda_i) | bus_stop_ev);
    done_evt = tick &
               ((((st == S_WACK) | (st == S_RACK)) & (qc == 2'd3) & ~c_sto) |
                ((st == S_STOP) & (qc == 2'd2)));
  end

  // Sequential logic
  always_ff @(posedge clk) begin
    if (rst) begin
      prer     <= 16'hFFFF;
      ctr      <= 8'h00;
      txr      <= 8'h00;
      rxr      <= 8'h00;
      st       <= S_IDLE;
      qc       <= 2'd0;
      bc       <= 3'd0;
      sh       <= 8'h00;
      c_sta    <= 1'b0;
      c_sto    <= 1'b0;
      c_rd     <= 1'b0;
      c_wr     <= 1'b0;
      c_ack    <= 1'b0;
      hold     <= 1'b0;
      al       <= 1'b0;
      tip      <= 1'b0;
      irq      <= 1'b0;
      busy     <= 1'b0;
      rxack    <= 1'b0;
      ack_q    <= 1'b0;
      dat_q    <= 8'h00;
      cnt      <= 16'd0;
      scl_prev <= 1'b1;
      sda_prev <= 1'b1;
    end else begin
      ack_q    <= access;
      scl_prev <= scl_i;
      sda_prev <= sda_i;

      // Bus register access
      if (access) begin
        dat_q <= rd_val;
        if (we_i) begin
          case (adr_i)
            3'd0: prer[7:0]  <= dat_i;
            3'd1: prer[15:8] <= dat_i;
            3'd2: ctr        <= {dat_i[7:6], 6'b000000};
            3'd3: txr        <= dat_i;
            default: ;
          endcase
        end
      end

      // Bus busy tracking
      if (bus_start)
        busy <= 1'b1;
      else if (bus_stop)
        busy <= 1'b0;

      // Command engine
      if (cmd_ok) begin
        c_sta <= dat_i[7];
        c_sto <= dat_i[6];
        c_rd  <= dat_i[5];
        c_wr  <= dat_i[4];
        c_ack <= dat_i[3];
        cnt   <= 16'd0;
        bc    <= 3'd0;
        sh    <= txr;
        if (dat_i[5] | dat_i[4]) tip <= 1'b1;
        if (dat_i[7]) al <= 1'b0;
        if (dat_i[7]) begin
          st <= S_START;
          qc <= hold ? 2'd0 : 2'd1;
        end else if (dat_i[4]) begin
          st <= S_WBIT;
          qc <= 2'd0;
        end else if (dat_i[5]) begin
          st <= S_RBIT;
          qc <= 2'd0;
        end else begin
          st <= S_STOP;
          qc <= 2'd0;
        end
      end else if (st == S_IDLE) begin
        cnt <= 16'd0;
        qc  <= 2'd0;
      end else if (al_evt) begin
        st   <= S_IDLE;
        hold <= 1'b0;
        al   <= 1'b1;
        tip  <= 1'b0;
        cnt  <= 16'd0;
        qc   <= 2'd0;
      end else begin
        if (tick)
          cnt <= 16'd0;
        else if (en)
          cnt <= cnt + 16'd1;

        if (tick) begin
          qc <= qc + 2'd1;
          case (st)
            S_START: begin
              if (qc == 2'd3) begin
                if (c_wr)      st <= S_WBIT;
                else if (c_rd) st <= S_RBIT;
                else           st <= S_STOP;
              end
            end
            S_WBIT: begin
              if (qc == 2'd3) begin
                sh <= {sh[6:0], 1'b0};
                bc <= bc + 3'd1;
                if (bc == 3'd7) st <= S_WACK;
              end
            end
            S_WACK: begin
              if (qc == 2'd1) rxack <= sda_i;
              if (qc == 2'd3) begin
                if (c_sto) st <= S_STOP;
                else begin
                  st   <= S_IDLE;
                  hold <= 1'b1;
                end
              end
            end
            S_RBIT: begin
              if (qc == 2'd1) sh <= {sh[6:0], sda_i};
              if (qc == 2'd3) begin
                bc <= bc + 3'd1;
                if (bc == 3'd7) st <= S_RACK;
              end
            end
            S_RACK: begin
              if (qc == 2'd3) begin
                rxr <= sh;
                if (c_sto) st <= S_STOP;
                else begin
                  st   <= S_IDLE;
                  hold <= 1'b1;
                end
              end
            end
            S_STOP: begin
              if (qc == 2'd2) begin
                st   <= S_IDLE;
                hold <= 1'b0;
              end
            end
            default: ;
          endcase
        end
      end

      // Interrupt flag and TIP handling
      if (iack) irq <= 1'b0;
      if (done_evt || al_evt) irq <= 1'b1;
      if (done_evt) tip <= 1'b0;
    end
  end

endmodule
