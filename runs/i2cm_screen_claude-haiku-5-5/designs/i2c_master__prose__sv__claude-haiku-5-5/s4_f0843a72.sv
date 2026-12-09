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
    S_IDLE, S_START, S_WBIT, S_WACK, S_RBIT, S_RACK, S_STOP
  } state_t;

  typedef struct packed {
    logic sta;
    logic sto;
    logic rd;
    logic wr;
    logic ack;
  } cmd_t;

  state_t      state;
  cmd_t        cmd;
  logic [15:0] prer;
  logic [1:0]  ctr;      // [1] = EN, [0] = IEN
  logic [7:0]  txr;
  logic [7:0]  rxr;
  logic        rxack;
  logic        busy;
  logic        al;
  logic        tip;
  logic        ifl;
  logic [15:0] cnt;
  logic [1:0]  ph;
  logic [2:0]  bitc;
  logic        sda_q;
  logic        scl_q;

  logic        acc;
  logic        tick;
  logic        adv;
  logic        start_det;
  logic        stop_det;
  logic        sample_al;
  logic        stop_al;
  logic        al_ev;
  logic        done;
  logic        t_scl;
  logic        t_sda;
  logic [7:0]  rd_val;

  always_comb acc = cyc_i && stb_i && !ack_o;

  always_comb tick = (cnt == prer);

  always_comb adv = (ph == 2'd1) ? (tick && scl_i) : tick;

  always_comb begin
    start_det = scl_i && scl_q && sda_q && !sda_i;
    stop_det  = scl_i && scl_q && !sda_q && sda_i;
  end

  always_comb begin
    done = (state == S_STOP) ||
           ((state == S_WACK || state == S_RACK) && !cmd.sto);
  end

  // Sampling-related arbitration check
  always_comb begin
    sample_al = 1'b0;
    if ((state != S_IDLE) && adv && (ph == 2'd2)) begin
      case (state)
        S_WBIT:  sample_al = txr[bitc] && !sda_i;
        S_RACK:  sample_al = cmd.ack && !sda_i;
        default: sample_al = 1'b0;
      endcase
    end
    stop_al = (state != S_IDLE) && (state != S_STOP) && stop_det;
    al_ev   = sample_al || stop_al;
  end

  // Line drive table: next scl/sda values per state and phase
  always_comb begin
    t_scl = scl_o;
    t_sda = sda_o;
    case (state)
      S_START: begin
        case (ph)
          2'd0:    begin t_scl = scl_o; t_sda = 1'b1; end
          2'd1:    begin t_scl = 1'b1;  t_sda = 1'b1; end
          2'd2:    begin t_scl = 1'b1;  t_sda = 1'b0; end
          default: begin t_scl = 1'b0;  t_sda = 1'b0; end
        endcase
      end
      S_WBIT: begin
        t_sda = txr[bitc];
        t_scl = (ph == 2'd1) || (ph == 2'd2);
      end
      S_WACK, S_RBIT: begin
        t_sda = 1'b1;
        t_scl = (ph == 2'd1) || (ph == 2'd2);
      end
      S_RACK: begin
        t_sda = cmd.ack;
        t_scl = (ph == 2'd1) || (ph == 2'd2);
      end
      S_STOP: begin
        case (ph)
          2'd0:    begin t_scl = 1'b0; t_sda = 1'b0; end
          2'd1:    begin t_scl = 1'b1; t_sda = 1'b0; end
          2'd2:    begin t_scl = 1'b1; t_sda = 1'b0; end
          default: begin t_scl = 1'b1; t_sda = 1'b1; end
        endcase
      end
      default: begin
        t_scl = scl_o;
        t_sda = sda_o;
      end
    endcase
  end

  // Read multiplexer
  always_comb begin
    case (adr_i)
      3'd0:    rd_val = prer[7:0];
      3'd1:    rd_val = prer[15:8];
      3'd2:    rd_val = {ctr, 6'b000000};
      3'd3:    rd_val = rxr;
      3'd4:    rd_val = {rxack, busy, al, 3'b000, tip, ifl};
      default: rd_val = 8'h00;
    endcase
  end

  always_comb inta_o = ifl & ctr[0];

  always_ff @(posedge clk) begin
    if (rst) begin
      ack_o  <= 1'b0;
      dat_o  <= 8'h00;
      scl_o  <= 1'b1;
      sda_o  <= 1'b1;
      prer   <= 16'hFFFF;
      ctr    <= 2'b00;
      txr    <= 8'h00;
      rxr    <= 8'h00;
      rxack  <= 1'b0;
      busy   <= 1'b0;
      al     <= 1'b0;
      tip    <= 1'b0;
      ifl    <= 1'b0;
      cnt    <= 16'd0;
      ph     <= 2'd0;
      bitc   <= 3'd7;
      state  <= S_IDLE;
      cmd    <= '0;
      sda_q  <= 1'b1;
      scl_q  <= 1'b1;
    end else begin
      ack_o <= acc;
      sda_q <= sda_i;
      scl_q <= scl_i;

      // Bus register access
      if (acc) begin
        dat_o <= rd_val;
        if (we_i) begin
          case (adr_i)
            3'd0: prer[7:0]  <= dat_i;
            3'd1: prer[15:8] <= dat_i;
            3'd2: ctr        <= dat_i[7:6];
            3'd3: txr        <= dat_i;
            3'd4: begin
              if (dat_i[0]) ifl <= 1'b0;
              if (ctr[1] && (state == S_IDLE) && (dat_i[6] || dat_i[5] || dat_i[4])) begin
                cmd <= {dat_i[7], dat_i[6], dat_i[5], dat_i[4], dat_i[3]};
                if (dat_i[7]) al <= 1'b0;
                tip  <= 1'b1;
                cnt  <= 16'd0;
                ph   <= 2'd0;
                bitc <= 3'd7;
                if (dat_i[7])       state <= S_START;
                else if (dat_i[4])  state <= S_WBIT;
                else if (dat_i[5])  state <= S_RBIT;
                else                state <= S_STOP;
              end
            end
            default: ;
          endcase
        end
      end

      // Bus activity monitor for BUSY
      if (start_det)
        busy <= 1'b1;
      else if (stop_det)
        busy <= 1'b0;

      // Bit-level sequencing
      if (state != S_IDLE) begin
        if (adv) begin
          cnt <= 16'd0;
          ph  <= ph + 2'd1;
          if (ph == 2'd2) begin
            if (state == S_WACK) rxack <= sda_i;
            if (state == S_RBIT) rxr   <= {rxr[6:0], sda_i};
          end
          if (ph == 2'd3) begin
            if (done) begin
              state <= S_IDLE;
              tip   <= 1'b0;
              ifl   <= 1'b1;
            end else begin
              case (state)
                S_START: begin
                  state <= cmd.wr ? S_WBIT : S_RBIT;
                  bitc  <= 3'd7;
                end
                S_WBIT: begin
                  if (bitc == 3'd0) state <= S_WACK;
                  else              bitc <= bitc - 3'd1;
                end
                S_RBIT: begin
                  if (bitc == 3'd0) state <= S_RACK;
                  else              bitc <= bitc - 3'd1;
                end
                S_WACK, S_RACK: state <= S_STOP;
                default: ;
              endcase
            end
          end
        end else if (!tick) begin
          cnt <= cnt + 16'd1;
        end
      end

      // Output drive and arbitration loss
      if (al_ev) begin
        state <= S_IDLE;
        scl_o <= 1'b1;
        sda_o <= 1'b1;
        al    <= 1'b1;
        ifl   <= 1'b1;
        tip   <= 1'b0;
        ph    <= 2'd0;
        cnt   <= 16'd0;
      end else if (state != S_IDLE) begin
        scl_o <= t_scl;
        sda_o <= t_sda;
      end
    end
  end

endmodule
