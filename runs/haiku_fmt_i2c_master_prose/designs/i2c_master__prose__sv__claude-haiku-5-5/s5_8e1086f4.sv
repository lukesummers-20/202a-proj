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

  state_t      state;
  logic [15:0] prer;
  logic        en, ien;
  logic [7:0]  txr, rxr, shr;
  logic        tip, al, busy, rxack, if_flag, held;
  logic        c_wr, c_sto, c_ack;
  logic [1:0]  q;
  logic [15:0] qc;
  logic [2:0]  nbit;
  logic        prev_scl, prev_sda;
  logic        scl_t, sda_t;
  logic [7:0]  rdval;
  logic        acc, cmd_ok, stall, run, tick, bus_start, bus_stop, arb;

  assign acc       = cyc_i & stb_i & ~ack_o;
  assign cmd_ok    = acc & we_i & (adr_i == 3'd4) & en & ~tip &
                     (dat_i[6] | dat_i[5] | dat_i[4]);
  assign bus_start = scl_i & prev_scl & prev_sda & ~sda_i;
  assign bus_stop  = scl_i & prev_scl & ~prev_sda & sda_i;

  assign scl_o  = scl_t;
  assign sda_o  = sda_t;
  assign inta_o = if_flag & ien;

  assign stall = scl_t & ~scl_i;
  assign run   = (state != S_IDLE) & ~stall;
  assign tick  = run & (qc == prer);

  // arbitration lost: STOP seen on bus while not generating one,
  // or sending a 1 (data bit or own NACK) while sda_i is 0 in the high phase
  assign arb = (tip & bus_stop & (state != S_STOP)) |
               (tick & (q == 2'd2) & sda_t & ~sda_i &
                ((state == S_WBIT) | ((state == S_RACK) & c_ack)));

  // per-quarter line levels
  always_comb begin
    scl_t = 1'b1;
    sda_t = 1'b1;
    case (state)
      S_IDLE: begin
        scl_t = ~held;
        sda_t = 1'b1;
      end
      S_START: begin
        case (q)
          2'd0: begin scl_t = ~held; sda_t = 1'b1; end
          2'd1: begin scl_t = 1'b1;  sda_t = 1'b1; end
          2'd2: begin scl_t = 1'b1;  sda_t = 1'b0; end
          default: begin scl_t = 1'b0; sda_t = 1'b0; end
        endcase
      end
      S_WBIT: begin
        scl_t = (q == 2'd1) | (q == 2'd2);
        sda_t = shr[7];
      end
      S_WACK: begin
        scl_t = (q == 2'd1) | (q == 2'd2);
        sda_t = 1'b1;
      end
      S_RBIT: begin
        scl_t = (q == 2'd1) | (q == 2'd2);
        sda_t = 1'b1;
      end
      S_RACK: begin
        scl_t = (q == 2'd1) | (q == 2'd2);
        sda_t = c_ack;
      end
      S_STOP: begin
        case (q)
          2'd0: begin scl_t = 1'b0; sda_t = 1'b0; end
          2'd1: begin scl_t = 1'b1; sda_t = 1'b0; end
          2'd2: begin scl_t = 1'b1; sda_t = 1'b0; end
          default: begin scl_t = 1'b1; sda_t = 1'b1; end
        endcase
      end
      default: begin
        scl_t = 1'b1;
        sda_t = 1'b1;
      end
    endcase
  end

  // register read mux
  always_comb begin
    case (adr_i)
      3'd0:    rdval = prer[7:0];
      3'd1:    rdval = prer[15:8];
      3'd2:    rdval = {en, ien, 6'b0};
      3'd3:    rdval = rxr;
      3'd4:    rdval = {rxack, busy, al, 3'b000, tip, if_flag};
      default: rdval = 8'h00;
    endcase
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      prer     <= 16'hFFFF;
      en       <= 1'b0;
      ien      <= 1'b0;
      txr      <= 8'h00;
      rxr      <= 8'h00;
      shr      <= 8'h00;
      tip      <= 1'b0;
      al       <= 1'b0;
      busy     <= 1'b0;
      rxack    <= 1'b0;
      if_flag  <= 1'b0;
      held     <= 1'b0;
      c_wr     <= 1'b0;
      c_sto    <= 1'b0;
      c_ack    <= 1'b0;
      q        <= 2'd0;
      qc       <= 16'd0;
      nbit     <= 3'd0;
      prev_scl <= 1'b1;
      prev_sda <= 1'b1;
      state    <= S_IDLE;
      ack_o    <= 1'b0;
      dat_o    <= 8'h00;
    end else begin
      ack_o    <= acc;
      prev_scl <= scl_i;
      prev_sda <= sda_i;

      if (bus_stop)       busy <= 1'b0;
      else if (bus_start) busy <= 1'b1;

      if (acc) dat_o <= rdval;

      // register writes
      if (acc && we_i) begin
        case (adr_i)
          3'd0: prer[7:0]  <= dat_i;
          3'd1: prer[15:8] <= dat_i;
          3'd2: begin
            en  <= dat_i[7];
            ien <= dat_i[6];
          end
          3'd3: txr <= dat_i;
          3'd4: if (dat_i[0]) if_flag <= 1'b0;
          default: ;
        endcase
      end

      // command acceptance
      if (cmd_ok) begin
        c_wr  <= dat_i[4];
        c_sto <= dat_i[6];
        c_ack <= dat_i[3];
        if (dat_i[7]) al <= 1'b0;
        tip   <= 1'b1;
        nbit  <= 3'd0;
        shr   <= txr;
        q     <= 2'd0;
        qc    <= 16'd0;
        if (dat_i[7])      state <= S_START;
        else if (dat_i[4]) state <= S_WBIT;
        else if (dat_i[5]) state <= S_RBIT;
        else               state <= S_STOP;
      end else if (arb) begin
        state   <= S_IDLE;
        tip     <= 1'b0;
        al      <= 1'b1;
        if_flag <= 1'b1;
        held    <= 1'b0;
        q       <= 2'd0;
        qc      <= 16'd0;
      end else if (state != S_IDLE) begin
        if (!stall) begin
          if (tick) begin
            qc <= 16'd0;
            q  <= q + 2'd1;
            case (state)
              S_START: begin
                if (q == 2'd3) begin
                  state <= c_wr ? S_WBIT : S_RBIT;
                  nbit  <= 3'd0;
                end
              end
              S_WBIT: begin
                if (q == 2'd3) begin
                  shr <= {shr[6:0], 1'b0};
                  if (nbit == 3'd7) state <= S_WACK;
                  else              nbit <= nbit + 3'd1;
                end
              end
              S_WACK: begin
                if (q == 2'd2) rxack <= sda_i;
                if (q == 2'd3) begin
                  if (c_sto) state <= S_STOP;
                  else begin
                    state   <= S_IDLE;
                    tip     <= 1'b0;
                    if_flag <= 1'b1;
                    held    <= 1'b1;
                  end
                end
              end
              S_RBIT: begin
                if (q == 2'd2) rxr <= {rxr[6:0], sda_i};
                if (q == 2'd3) begin
                  if (nbit == 3'd7) state <= S_RACK;
                  else              nbit <= nbit + 3'd1;
                end
              end
              S_RACK: begin
                if (q == 2'd3) begin
                  if (c_sto) state <= S_STOP;
                  else begin
                    state   <= S_IDLE;
                    tip     <= 1'b0;
                    if_flag <= 1'b1;
                    held    <= 1'b1;
                  end
                end
              end
              S_STOP: begin
                if (q == 2'd3) begin
                  state   <= S_IDLE;
                  tip     <= 1'b0;
                  if_flag <= 1'b1;
                  held    <= 1'b0;
                end
              end
              default: ;
            endcase
          end else begin
            qc <= qc + 16'd1;
          end
        end
      end else begin
        qc <= 16'd0;
        q  <= 2'd0;
      end
    end
  end

endmodule
